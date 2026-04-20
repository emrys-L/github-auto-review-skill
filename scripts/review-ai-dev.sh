#!/bin/bash
set -euo pipefail

# ⚠️ 关键约束：
# 1. 必须在 ai-dev 分支运行审查
# 2. 审查通过后禁止自动合并到 main
# 3. 合并到 main 必须人工确认

# 参数解析
BASE_COMMIT_INPUT=""
ISSUE_NUMBER=""

# 支持 --base 参数指定基准分支/Commit
while [[ $# -gt 0 ]]; do
    case $1 in
        --base|-b)
            if [[ $# -lt 2 ]]; then
                echo "❌ 错误：--base 参数需要指定基准分支或 Commit SHA"
                echo "   用法：./scripts/review-ai-dev.sh --base main <ISSUE_NUMBER>"
                exit 1
            fi
            BASE_COMMIT_INPUT="$2"
            shift 2
            ;;
        *)
            # 位置参数作为 Issue 编号
            if [[ -n "$ISSUE_NUMBER" ]]; then
                echo "⚠️  警告：检测到多个位置参数，将使用最后一个作为 Issue 编号"
            fi
            ISSUE_NUMBER="$1"
            shift
            ;;
    esac
done

# 检查 Issue 编号是否提供
if [[ -z "$ISSUE_NUMBER" ]]; then
    echo "❌ 错误：未提供 Issue 编号"
    echo "   用法：./scripts/review-ai-dev.sh [--base <分支|Commit>] <ISSUE_NUMBER>"
    exit 1
fi

# 配置
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BRANCH="ai-dev"
PROCESSING_DIR="/tmp/issue-processing-email"
ISSUE_LABEL="auto-review"
REPO="emrys-L/ColdWar-Email-Analysis"
REVIEW_TIMEOUT=300  # 审查超时时间（秒）

# 日志文件初始化（在函数使用前定义）
LOG_FILE="/tmp/claude-review-$(date +%Y%m%d).log"

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" | tee -a "$LOG_FILE"
}

# 加载 Opus 组 API Key
source ~/.local/bin/opusgrup

cd "$REPO_DIR" || { echo "❌ 仓库目录不存在"; exit 1; }

# 检查 jq 是否安装
if ! command -v jq &> /dev/null; then
    log "❌ jq 未安装，请先运行：sudo apt-get install jq"
    exit 1
fi

# ============================================================
# Issue 编号检查（支持自动提取）
# ============================================================
if [[ -z "$ISSUE_NUMBER" ]]; then
    log "⚠️ 未传入 Issue 编号，尝试从最近提交自动提取..."
    
    # 从最近 1 个提交的 message 中提取 Issue 编号（通用模式：#\d+）
    ISSUE_NUMBER=$(git log -1 --oneline | grep -oP '#\K\d+' | head -1 || true)
    
    if [[ -n "$ISSUE_NUMBER" ]]; then
        COMMIT_MSG=$(git log -1 --oneline)
        log "📍 自动提取 Issue 编号：#$ISSUE_NUMBER（来自：$COMMIT_MSG）"
    else
        log "❌ 错误：无法从最近提交中提取 Issue 编号"
        log "   请确保提交 message 包含 Issue 编号（如：fix: 修复问题 #42）"
        log "   或手动运行：./scripts/review-ai-dev.sh <ISSUE_NUMBER>"
        exit 1
    fi
fi

git fetch origin --quiet

# 检查 ai-dev 是否存在且有新提交
if ! git rev-parse --verify "$BRANCH" >/dev/null 2>&1; then
    log "❌ 分支 $BRANCH 不存在"
    exit 1
fi

# ============ 获取基准 Commit（增强版：支持 --base 参数） ============
BASE_FILE="$PROCESSING_DIR/issue-${ISSUE_NUMBER}.base"

# 优先级 1：--base 参数指定的基准
if [[ -n "$BASE_COMMIT_INPUT" ]]; then
    # 检查是否是分支名或 Commit SHA
    if git rev-parse --verify "$BASE_COMMIT_INPUT" >/dev/null 2>&1; then
        BASE_COMMIT=$(git rev-parse "$BASE_COMMIT_INPUT")
        log "📍 使用 --base 参数指定的基准：$BASE_COMMIT_INPUT -> $BASE_COMMIT"
        # 持久化基准文件（与其他路径保持一致）
        mkdir -p "$PROCESSING_DIR"
        echo "$BASE_COMMIT" > "$BASE_FILE"
        log "📝 已创建基准文件：$BASE_FILE"
    else
        log "❌ 错误：--base 参数指定的基准无效：$BASE_COMMIT_INPUT"
        log "   请使用有效的分支名（如 main）或 Commit SHA"
        exit 1
    fi

# 优先级 2：基准文件（轮询脚本记录）
elif [[ -f "$BASE_FILE" ]]; then
    BASE_COMMIT=$(cat "$BASE_FILE")
    log "📍 读取基准 Commit (Issue #$ISSUE_NUMBER): $BASE_COMMIT"

# 优先级 3：从 Issue Body 恢复
else
    log "⚠️ 未找到基准文件，尝试从 Issue Body 恢复..."
    ISSUE_BODY=$(gh issue view "$ISSUE_NUMBER" --repo "$REPO" --json body -q '.body' 2>/dev/null || echo "")
    BASE_COMMIT=$(echo "$ISSUE_BODY" | grep -oP '(?<=<!-- BASE_COMMIT: )[a-f0-9]+(?= -->)' | head -1 || echo "")
    
    if [[ -n "$BASE_COMMIT" ]]; then
        log "📍 从 Issue Body 恢复基准 Commit: $BASE_COMMIT"
        mkdir -p "$PROCESSING_DIR"
        echo "$BASE_COMMIT" > "$BASE_FILE"
        log "📝 已补写基准文件：$BASE_FILE"
    else
        # 恢复失败，使用 HEAD~1 作为基准
        log "⚠️ 无法从 Issue Body 恢复，使用 HEAD~1 作为基准（假设刚提交）"
        
        if ! git rev-parse HEAD~1 >/dev/null 2>&1; then
            log "❌ 错误：当前只有 1 个提交，无法使用 HEAD~1 作为基准"
            log "   请确保至少有一个提交后再运行审查"
            exit 1
        fi
        
        BASE_COMMIT=$(git rev-parse HEAD~1)
        log "📍 基准 Commit (HEAD~1): $BASE_COMMIT"
        
        mkdir -p "$PROCESSING_DIR"
        echo "$BASE_COMMIT" > "$BASE_FILE"
        log "📝 已创建基准文件：$BASE_FILE"
    fi
fi
# ============================================================

# 创建临时文件
DIFF_FILE=$(mktemp)
OUTPUT_FILE=$(mktemp)
PROMPT_FILE=$(mktemp)

# 清理函数
cleanup() {
    rm -f "$DIFF_FILE" "$OUTPUT_FILE" "$PROMPT_FILE" 2>/dev/null
}
trap cleanup EXIT

# 保存 diff 到临时文件
log "📊 获取代码差异..."
git diff "$BASE_COMMIT"...HEAD > "$DIFF_FILE" 2>>"$LOG_FILE"

if [ ! -s "$DIFF_FILE" ]; then
    log "✅ 没有代码变更，无需审查。"
    exit 0
fi

DIFF_SIZE=$(wc -l < "$DIFF_FILE")
log "📝 代码差异：$DIFF_SIZE 行（基准：${BASE_COMMIT:0:7}）"

# ============================================================
# 构建 Prompt 文件
# ============================================================
cat > "$PROMPT_FILE" << 'PROMPT_EOF'
只检查这次新增或修改的部分。

你必须严格以 JSON 格式输出审查结果，不要添加任何 Markdown 代码块标记（如 ```json）之外的文字。

JSON 格式如下：
{
  "passed": true/false,
  "issues": [
    {
      "file": "文件名",
      "line": 行号（可选）,
      "severity": "critical/warning/suggestion",
      "description": "问题描述"
    }
  ]
}

规则：
1. 如果代码没有问题，将 "passed" 设为 true，"issues" 设为空数组 []。
2. 如果有问题（无论新旧），将 "passed" 设为 false，并在 "issues" 中列出所有问题。
3. **绝对不要**在 JSON 之外输出任何文字（包括"审查通过"等）。

以下是 git diff 内容：
PROMPT_EOF

# 追加 diff 内容到 prompt 文件
cat "$DIFF_FILE" >> "$PROMPT_FILE"

# ============================================================
# 执行代码审查（带超时控制）
log "🔍 开始代码审查（超时：${REVIEW_TIMEOUT}秒）..."
START_TIME=$(date +%s)

# 使用 timeout 命令，防止无限等待
timeout "$REVIEW_TIMEOUT" claude -p --output-format text < "$PROMPT_FILE" > "$OUTPUT_FILE" 2>&1
REVIEW_EXIT_CODE=$?

END_TIME=$(date +%s)
DURATION=$((END_TIME - START_TIME))

# 检查超时
if [ $REVIEW_EXIT_CODE -eq 124 ]; then
    log "⏰ 审查超时（${REVIEW_TIMEOUT}秒），需要人工审查"
    
    # 创建超时 Issue
    ISSUE_URL=$(gh issue create \
        --title "⏰ 审查超时 - $(date +%Y-%m-%d)" \
        --body "## 审查超时通知

**超时时间**: ${REVIEW_TIMEOUT}秒
**分支**: $BRANCH
**代码差异**: $DIFF_SIZE 行
**耗时**: ${DURATION}秒

**处理建议**:
1. diff 过大，建议拆分提交
2. 或手动运行 claude-review 审查
3. 或联系管理员调整超时时间

---
*此 Issue 由脚本自动创建*" \
        --label "$ISSUE_LABEL" \
        --repo "$REPO" 2>&1 || echo "创建 Issue 失败")
    
    log "📋 已创建超时 Issue: $ISSUE_URL"
    log "📝 审查日志：$LOG_FILE"
    exit 1
fi

# 读取审查结果
REVIEW_OUTPUT=$(cat "$OUTPUT_FILE")
OUTPUT_SIZE=$(echo "$REVIEW_OUTPUT" | wc -c)

log "✅ 审查完成（耗时：${DURATION}秒，输出：$OUTPUT_SIZE 字符）"

# 记录审查结果到日志
log "--- 审查结果 ---"
log "$REVIEW_OUTPUT"
log "--- 审查结果结束 ---"

# ============================================================
# 判断审查结果并创建 Issue（解析 JSON 结构化输出）
# ============================================================
# 提取 JSON 部分（去除 Markdown 代码块标记）
REVIEW_JSON=$(echo "$REVIEW_OUTPUT" | sed -n '/```json/,/```/p' | sed '1d;$d')

# 如果未找到 JSON，尝试直接使用原始输出（兼容旧格式）
if [ -z "$REVIEW_JSON" ]; then
    REVIEW_JSON="$REVIEW_OUTPUT"
fi

# 解析 passed 字段
PASSED=$(echo "$REVIEW_JSON" | jq -r '.passed' 2>/dev/null)

if [[ "$PASSED" == "true" ]]; then
    log "✅ 审查通过，创建 review-passed Issue"
    log "⚠️ 注意：审查通过，但禁止自动合并到 main"
    log "⚠️ 必须人工确认后，才能合并到 main"
    
    ISSUE_URL=$(gh issue create \
        --title "✅ 审查通过 - $(date +%Y-%m-%d)" \
        --body "$REVIEW_OUTPUT

---

⚠️ **重要提示**：
- 代码已审查通过，但**未自动合并到 main**
- 请人工确认后，手动执行合并：
  \`\`\`bash
  git checkout main && git merge ai-dev && git push origin ai-dev main
  \`\`\`
" \
        --label "review-passed" \
        --repo "$REPO" 2>&1 || echo "创建 Issue 失败")
    
    log "📋 Issue: $ISSUE_URL"
else
    log "⚠️ 发现问题，创建 auto-review Issue"
    
    # 从 JSON 提取问题清单，格式化为 Markdown（包含行号）
    ISSUES_MD=$(echo "$REVIEW_JSON" | jq -r '.issues[]? | "### \(.severity | ascii_upcase): \(.file):\(.line // "")\n\(.description)"' 2>/dev/null)
    
    # 如果没有提取到问题（可能是旧格式），使用原始输出
    if [ -z "$ISSUES_MD" ]; then
        ISSUES_MD="$REVIEW_OUTPUT"
    fi
    
    ISSUE_URL=$(gh issue create \
        --title "🔍 代码审查报告 - $(date +%Y-%m-%d)" \
        --body "## 审查问题清单

$ISSUES_MD" \
        --label "$ISSUE_LABEL" \
        --repo "$REPO" 2>&1 || echo "创建 Issue 失败")
    
    log "📋 Issue: $ISSUE_URL"
fi

log "📝 审查日志：$LOG_FILE"
log "✅ 审查流程完成"
