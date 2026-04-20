# GitHub Auto Review Skill

GitHub + Claude + Opencode 自动审查系统

## 功能

- 🔍 **自动轮询** - 轮询 GitHub Issues（`auto-review` 标签）
- 🤖 **Claude 审查** - 调用 Claude 进行代码审查
- 🔧 **自动修复** - Opencode 自动修复代码问题
- 📊 **基准管理** - 精确控制审查范围（基准 Commit 机制）
- 🔔 **钉钉通知** - 修复完成/审查通过/失败告警

## 系统架构

```
┌─────────────┐     ┌──────────────┐     ┌─────────────┐
│  GitHub     │────▶│  poll-issues │────▶│  opencode   │
│  Issues     │     │   轮询脚本    │     │   修复      │
└─────────────┘     └──────────────┘     └─────────────┘
                           │                    │
                           ▼                    ▼
                    ┌──────────────┐     ┌─────────────┐
                    │ review-ai    │◀────│  提交代码   │
                    │  审查脚本     │     │  到分支     │
                    └──────────────┘     └─────────────┘
                           │
                           ▼
                    ┌──────────────┐
                    │   Claude     │
                    │   审查       │
                    └──────────────┘
```

## 安装

### 前置要求

- GitHub CLI (`gh`)
- Opencode CLI
- `jq`
- Bash 4.0+

### 安装步骤

```bash
# 1. 克隆仓库
git clone https://github.com/emrys-L/github-auto-review-skill.git
cd github-auto-review-skill

# 2. 运行初始化脚本
./scripts/setup.sh

# 3. 配置仓库（编辑 config/repos.yaml）
vim config/repos.yaml

# 4. 验证安装
./scripts/poll-issues.sh --help
```

## 配置

### 仓库配置 (config/repos.yaml)

```yaml
repos:
  - name: my-project
    owner: emrys-L
    repo: my-project
    branch: dev
    poll_interval: 60        # 轮询间隔（秒）
    fix_timeout: 120         # 修复超时（秒）
    max_retry: 3             # 最大重试次数
    labels:
      review: auto-review
      passed: review-passed
      fixed: fixed
```

### 环境变量

```bash
export GITHUB_REPO=emrys-L/ColdWar-Email-Analysis
export REVIEW_BRANCH=ai-dev
export REVIEW_LABEL=auto-review
export PASS_LABEL=review-passed
export LOG_DIR=/tmp/github-review
```

## 使用

### 启动轮询

```bash
# 启动轮询（后台运行）
./scripts/poll-issues.sh 60 0

# 启动轮询（指定轮询次数）
./scripts/poll-issues.sh 30 10

# 停止轮询
pkill -f poll-issues.sh
```

### 手动审查

```bash
# 审查指定 Issue
./scripts/review-ai-dev.sh 42

# 审查最近提交（自动提取 Issue 编号）
./scripts/review-ai-dev.sh

# 指定基准 Commit
./scripts/review-ai-dev.sh --base main 42
```

### 基准管理

```bash
# 记录基准
./utils/benchmark.sh record 42 /path/to/repo

# 读取基准
./utils/benchmark.sh read 42

# 清理基准
./utils/benchmark.sh cleanup 42

# 列出所有基准
./utils/benchmark.sh list
```

## 工作流

```
1. 开发者在 ai-dev 分支开发
   ↓
2. 提交代码（本地，不推送）
   ↓
3. 🛑 停止！询问用户是否运行审查
   ↓
4. 用户确认 → 运行审查：./scripts/review-ai-dev.sh <ISSUE_NUM>
   ↓
5. Claude 审查 → 创建 Issue
   ↓
6. poll-issues.sh 发现 Issue
   ↓
7. opencode 自动修复 → 提交到 ai-dev（本地，不推送）
   ↓
8. 返回步骤 3，直到审查通过
   ↓
9. 🛑 停止！询问用户是否合并到 main
   ↓
10. 用户明确确认 → git push origin ai-dev main
```

## ⚠️ 关键约束

### 1. 必须在 ai-dev 分支开发和审查

- ✅ 所有开发必须在 `ai-dev` 分支
- ✅ 审查脚本只检查 `ai-dev` 分支
- ❌ 禁止在 `main` 分支直接开发
- ❌ 禁止在审查通过前推送到远程

### 2. 合并到 main 必须人工同意

- ✅ 审查通过后**必须暂停**
- ✅ **必须询问用户**："审查通过，是否合并到 main 并推送到远程？"
- ✅ **用户明确回复"是"或"合并"后**，才能执行合并
- ❌ **禁止自动合并**，即使审查通过

### 正确流程

```bash
# 1. 在 ai-dev 分支开发
git checkout ai-dev

# 2. 提交代码（本地）
git add . && git commit -m "feat: 新功能 #42"

# 3. 🛑 停止！询问用户
echo "代码已提交到 ai-dev（本地），是否运行 claude-review？"

# 4. 用户确认后运行审查
./scripts/review-ai-dev.sh 42

# 5. 审查通过后 🛑 停止！询问用户
echo "审查通过，是否合并到 main 并推送到远程？"

# 6. 用户明确确认后合并
git checkout main && git merge ai-dev && git push origin ai-dev main
```

## 目录结构

```
github-auto-review-skill/
├── README.md                 # 本文档
├── skill.yaml                # Skill 定义
├── scripts/
│   ├── poll-issues.sh        # Issue 轮询脚本
│   ├── review-ai-dev.sh      # Claude 审查脚本
│   └── setup.sh              # 初始化脚本
├── config/
│   ├── repos.yaml            # 仓库配置
│   └── labels.yaml           # 标签配置
├── templates/
│   └── review-prompt.txt     # 审查 Prompt 模板
└── utils/
    └── benchmark.sh          # 基准管理工具
```

## 故障排除

### 轮询脚本无法启动

```bash
# 检查依赖
which gh opencode jq timeout

# 检查日志
tail -f /tmp/github-poll-*.log
```

### 审查超时

```bash
# 增加超时时间（编辑 review-ai-dev.sh）
REVIEW_TIMEOUT=600  # 改为 600 秒
```

### 基准文件丢失

```bash
# 从 Issue Body 恢复
./utils/benchmark.sh read <ISSUE_NUM>

# 或手动指定基准
./scripts/review-ai-dev.sh --base HEAD~1 <ISSUE_NUM>
```

## 许可证

MIT License

## 作者

Emrys Liang <emrys@example.com>

## 相关链接

- [GitHub 仓库](https://github.com/emrys-L/github-auto-review-skill)
- [Opencode 文档](https://opencode.ai)
- [GitHub CLI](https://cli.github.com)
