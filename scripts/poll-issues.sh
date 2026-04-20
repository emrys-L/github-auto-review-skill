#!/bin/bash
# GitHub Issue 轮询脚本（防并发 + 超时 + 重试限制 + 钉钉告警）
# 实例名：poll-email
# 仓库：emrys-L/ColdWar-Email-Analysis
# 分支：ai-dev
# 用法：./poll-issues.sh [轮询间隔秒数] [最大轮询次数]
#
# ⚠️ 关键约束：
# 1. 所有开发和审查必须在 ai-dev 分支
# 2. 合并到 main 前必须人工确认
# 3. 禁止自动推送到远程分支

set -eo pipefail

# ==================== 配置 ====================
REPO="emrys-L/ColdWar-Email-Analysis"
BRANCH="ai-dev"
LABEL="auto-review"
PASS_LABEL="review-passed"
INTERVAL=${1:-180}
MAX_ITERATIONS=${2:-0}
LOG_FILE="/tmp/github-poll-email-$(date +%Y%m%d).log"
PROCESSING_DIR="/tmp/issue-processing-email"
MAX_RETRY=3
FIX_TIMEOUT=120
# 钉钉通知脚本（已暂时注释）
# DINGTALK_NOTIFY="${HOME}/.openclaw/skills/dingtalk-dev-notify/notify.sh"
# ==============================================

# 单实例检查（使用 PID 文件）
PID_FILE="/tmp/poll-issues-${REPO//\//_}.pid"
if [[ -f "$PID_FILE" ]] && kill -0 "$(cat "$PID_FILE")" 2>/dev/null; then
    echo "[$(date)] ❌ 已有针对 $REPO 的轮询脚本在运行中 (PID $(cat "$PID_FILE"))，退出。" | tee -a "$LOG_FILE"
    exit 1
fi
echo $$ > "$PID_FILE"
trap 'log "🛑 收到终止信号，清理标记并退出"; rm -f "$PROCESSING_DIR"/* 2>/dev/null; rm -f "$PID_FILE" 2>/dev/null; exit 0' SIGINT SIGTERM

mkdir -p "$PROCESSING_DIR"

# 启动时清理超过 1 小时的过期标记文件
find "$PROCESSING_DIR" -name "*.processing" -mmin +60 -delete 2>/dev/null || true
find "$PROCESSING_DIR" -name "*.failcount" -mmin +60 -delete 2>/dev/null || true
find "$PROCESSING_DIR" -name "*.base" -mmin +60 -delete 2>/dev/null || true

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" | tee -a "$LOG_FILE"
}

# 依赖检查
if ! command -v gh >/dev/null 2>&1; then
    log "❌ 未找到 gh 命令"
    exit 1
fi
if ! command -v opencode >/dev/null 2>&1; then
    log "❌ 未找到 opencode 命令"
    exit 1
fi



log "🚀 启动 GitHub Issue 轮询"
log "   仓库：$REPO"
log "   标签：$LABEL"
log "   间隔：${INTERVAL}秒"
log "   超时：${FIX_TIMEOUT}秒，最大重试：$MAX_RETRY"
log "   日志：$LOG_FILE"
log ""

iteration=0
while true; do
    if [[ $MAX_ITERATIONS -gt 0 ]] && [[ $iteration -ge $MAX_ITERATIONS ]]; then
        log "🏁 已达最大轮询次数，退出"
        break
    fi
    : $((iteration++))
    log "🔄 第 $iteration 次轮询"

    ISSUE_JSON=$(gh issue list --repo "$REPO" --label "$LABEL" --state open --json number,title 2>/dev/null || echo "[]")
    ISSUE_COUNT=$(echo "$ISSUE_JSON" | jq '. | length' 2>/dev/null || echo "0")

    if [[ "$ISSUE_COUNT" -eq 0 ]]; then
        log "✅ 无待处理的 $LABEL Issue"
    else
        log "📋 发现 $ISSUE_COUNT 个待处理 Issue"
        echo "$ISSUE_JSON" | jq -c '.[]' 2>/dev/null | while read -r issue; do
            ISSUE_NUM=$(echo "$issue" | jq -r '.number')
            ISSUE_TITLE=$(echo "$issue" | jq -r '.title')
            [[ -z "$ISSUE_NUM" ]] && continue

            PROCESSING_FLAG="$PROCESSING_DIR/issue-${ISSUE_NUM}.processing"
            if [[ -f "$PROCESSING_FLAG" ]]; then
                FLAG_MTIME=$(stat -c %Y "$PROCESSING_FLAG" 2>/dev/null | head -1 || stat -f %m "$PROCESSING_FLAG" 2>/dev/null | head -1 || echo 0)
                FLAG_AGE=$(($(date +%s) - FLAG_MTIME))
                if [[ $FLAG_AGE -gt $FIX_TIMEOUT ]]; then
                    log "⚠️ Issue #${ISSUE_NUM} 处理超时，移除标记"
                    rm -f "$PROCESSING_FLAG"
                else
                    log "⏳ Issue #${ISSUE_NUM} 正在处理中，跳过"
                    continue
                fi
            fi

            FAIL_COUNT_FILE="$PROCESSING_DIR/issue-${ISSUE_NUM}.failcount"
            FAIL_COUNT=0
            [[ -f "$FAIL_COUNT_FILE" ]] && FAIL_COUNT=$(cat "$FAIL_COUNT_FILE")

            if [[ $FAIL_COUNT -ge $MAX_RETRY ]]; then
                log "❌ Issue #${ISSUE_NUM} 已失败 $FAIL_COUNT 次，超过最大重试，请人工介入"
                # 钉钉告警（已暂时注释）
                # if [[ -x "$DINGTALK_NOTIFY" ]]; then
                #     "$DINGTALK_NOTIFY" "修复失败 - 需人工" "test-webhook" "coldwar-test (Issue #${ISSUE_NUM})"
                # else
                #     log "⚠️ 钉钉通知脚本不可执行：$DINGTALK_NOTIFY"
                # fi
                continue
            fi

            touch "$PROCESSING_FLAG"

            # ============ 记录基准 Commit ============
            cd "$REPO_DIR"
            # 确保在 ai-dev 分支
            git checkout ai-dev >/dev/null 2>&1 || {
                log "❌ 无法切换到 ai-dev 分支"
                rm -f "$PROCESSING_FLAG"
                continue
            }
            BASE_COMMIT=$(git rev-parse HEAD)
            BASE_FILE="$PROCESSING_DIR/issue-${ISSUE_NUM}.base"
            # 仅在基准文件不存在时写入（保持首次基准）
            if [[ ! -f "$BASE_FILE" ]]; then
                echo "$BASE_COMMIT" > "$BASE_FILE"
                log "📍 记录基准 Commit: $BASE_COMMIT (Issue #${ISSUE_NUM})"
            else
                EXISTING_BASE=$(cat "$BASE_FILE")
                log "📍 基准文件已存在，保持：$EXISTING_BASE (Issue #${ISSUE_NUM})"
            fi
            cd "$PROCESSING_DIR/.."  # 返回原目录
            # ========================================

            log "🔧 调用 opencode 修复 Issue #${ISSUE_NUM} (尝试 $((FAIL_COUNT+1))/$MAX_RETRY)"

            if timeout --kill-after=10 ${FIX_TIMEOUT} opencode run "fix-issue $ISSUE_NUM" >> /tmp/opencode-fix.log 2>&1; then
                log "✅ opencode 已成功修复 #${ISSUE_NUM}"
                rm -f "$PROCESSING_FLAG" "$FAIL_COUNT_FILE"
                # 保留基准文件，供审查时使用
            else
                EXIT_CODE=$?
                if [[ $EXIT_CODE -eq 124 ]]; then
                    log "⏰ Issue #${ISSUE_NUM} 修复超时"
                else
                    log "❌ opencode 执行失败 #${ISSUE_NUM}，退出码 $EXIT_CODE"
                fi
                echo $((FAIL_COUNT+1)) > "$FAIL_COUNT_FILE"
                rm -f "$PROCESSING_FLAG"
                # 失败时清理基准文件（下次重试会重新记录）
                rm -f "$BASE_FILE"
            fi
        done
    fi

    # 检查 review-passed 标签的 Issue（Claude 审查通过）
    PASSED_ISSUES=$(gh issue list --repo "$REPO" --label "$PASS_LABEL" --state open --json number,title,updatedAt --jq '.[] | "\(.number)|\(.title)|\(.updatedAt)"' 2>/dev/null || echo "")
    if [[ -n "$PASSED_ISSUES" ]]; then
        echo "$PASSED_ISSUES" | while IFS='|' read -r ISSUE_NUM ISSUE_TITLE UPDATED_AT; do
            if [[ -n "$ISSUE_NUM" ]]; then
                log "🎉 发现 $PASS_LABEL Issue #${ISSUE_NUM}: $ISSUE_TITLE"
                # 钉钉通知（审查通过，已暂时注释）
                # if [[ -x "$DINGTALK_NOTIFY" ]]; then
                #     "$DINGTALK_NOTIFY" "审查通过" "$BRANCH" "$REPO" "$ISSUE_NUM" "" > /dev/null 2>&1
                #     log "✅ 已发送钉钉通知（审查通过） #${ISSUE_NUM}"
                # fi
            fi
        done
    fi

    if [[ $MAX_ITERATIONS -eq 0 ]] || [[ $iteration -lt $MAX_ITERATIONS ]]; then
        log "⏳ 等待 ${INTERVAL} 秒..."
        sleep "$INTERVAL"
    fi
done

log "🏁 轮询结束"
