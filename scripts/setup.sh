#!/bin/bash
# GitHub Auto Review Skill - 初始化脚本
# 用法：./setup.sh

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$SCRIPT_DIR"

echo "🚀 GitHub Auto Review Skill - 初始化安装"
echo ""

# 检查依赖
echo "📦 检查依赖..."
for cmd in gh opencode jq timeout; do
    if command -v "$cmd" >/dev/null 2>&1; then
        echo "  ✅ $cmd"
    else
        echo "  ❌ $cmd - 未安装"
        echo "     请运行：sudo apt-get install $cmd"
        exit 1
    fi
done

# 配置 GitHub 认证
echo ""
echo "🔐 检查 GitHub 认证..."
if gh auth status >/dev/null 2>&1; then
    echo "  ✅ GitHub 已认证"
else
    echo "  ⚠️  未检测到 GitHub 认证"
    echo "  请运行：gh auth login"
    read -p "是否现在进行认证？(y/n) " -n 1 -r
    echo
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        gh auth login
    fi
fi

# 创建日志目录
echo ""
echo "📁 创建日志目录..."
mkdir -p /tmp/github-review
mkdir -p /tmp/issue-processing
echo "  ✅ /tmp/github-review"
echo "  ✅ /tmp/issue-processing"

# 设置脚本权限
echo ""
echo "🔧 设置脚本权限..."
chmod +x scripts/*.sh utils/*.sh
echo "  ✅ scripts/poll-issues.sh"
echo "  ✅ scripts/review-ai-dev.sh"
echo "  ✅ utils/benchmark.sh"

# 检查配置文件
echo ""
echo "📋 检查配置文件..."
if [[ -f config/repos.yaml ]]; then
    echo "  ✅ config/repos.yaml"
    echo "     请根据实际需求编辑此文件"
else
    echo "  ❌ config/repos.yaml - 不存在"
fi

if [[ -f config/labels.yaml ]]; then
    echo "  ✅ config/labels.yaml"
else
    echo "  ❌ config/labels.yaml - 不存在"
fi

# 创建快捷命令（可选）
echo ""
echo "🔗 创建快捷命令..."
BIN_DIR="$HOME/.local/bin"
mkdir -p "$BIN_DIR"

cat > "$BIN_DIR/github-poll" << 'EOF'
#!/bin/bash
# 快捷命令：启动 GitHub Issue 轮询
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../github-auto-review-skill" && pwd)"
if [[ -x "$SCRIPT_DIR/scripts/poll-issues.sh" ]]; then
    "$SCRIPT_DIR/scripts/poll-issues.sh" "$@"
else
    echo "❌ 未找到 poll-issues.sh"
    echo "   请检查安装路径"
    exit 1
fi
EOF
chmod +x "$BIN_DIR/github-poll"
echo "  ✅ github-poll (添加到 PATH)"

cat > "$BIN_DIR/github-review" << 'EOF'
#!/bin/bash
# 快捷命令：手动触发代码审查
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../github-auto-review-skill" && pwd)"
if [[ -x "$SCRIPT_DIR/scripts/review-ai-dev.sh" ]]; then
    "$SCRIPT_DIR/scripts/review-ai-dev.sh" "$@"
else
    echo "❌ 未找到 review-ai-dev.sh"
    exit 1
fi
EOF
chmod +x "$BIN_DIR/github-review"
echo "  ✅ github-review (添加到 PATH)"

# 完成
echo ""
echo "✅ 初始化完成!"
echo ""
echo "📖 下一步:"
echo "  1. 编辑 config/repos.yaml 配置你的仓库"
echo "  2. 运行：github-poll 60 0  (启动轮询)"
echo "  3. 运行：github-review <ISSUE_NUM>  (手动审查)"
echo ""
echo "📚 查看文档：cat README.md"
echo ""
