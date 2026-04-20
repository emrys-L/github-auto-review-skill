#!/bin/bash
# 基准 Commit 管理工具
# 用法：./benchmark.sh <action> <issue_num> [repo_dir]

ACTION=$1
ISSUE_NUM=$2
REPO_DIR=${3:-.}
PROCESSING_DIR="/tmp/issue-processing"

case $ACTION in
    record)
        cd "$REPO_DIR" || { echo "❌ 仓库目录不存在"; exit 1; }
        BASE_COMMIT=$(git rev-parse HEAD)
        mkdir -p "$PROCESSING_DIR"
        echo "$BASE_COMMIT" > "$PROCESSING_DIR/issue-${ISSUE_NUM}.base"
        echo "📍 已记录基准：$BASE_COMMIT (Issue #$ISSUE_NUM)"
        ;;
    
    read)
        BASE_FILE="$PROCESSING_DIR/issue-${ISSUE_NUM}.base"
        if [[ -f "$BASE_FILE" ]]; then
            cat "$BASE_FILE"
        else
            echo "HEAD~1"
        fi
        ;;
    
    cleanup)
        BASE_FILE="$PROCESSING_DIR/issue-${ISSUE_NUM}.base"
        rm -f "$BASE_FILE"
        echo "✅ 已清理基准文件 (Issue #$ISSUE_NUM)"
        ;;
    
    list)
        echo "📋 基准文件列表:"
        ls -lh "$PROCESSING_DIR"/*.base 2>/dev/null || echo "  (无)"
        ;;
    
    *)
        echo "用法：$0 <record|read|cleanup|list> <issue_num> [repo_dir]"
        echo ""
        echo "动作:"
        echo "  record    - 记录当前 HEAD 为基准"
        echo "  read      - 读取基准 Commit"
        echo "  cleanup   - 清理基准文件"
        echo "  list      - 列出所有基准文件"
        exit 1
        ;;
esac
