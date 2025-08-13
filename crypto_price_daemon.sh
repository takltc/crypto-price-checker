#!/bin/bash
#
# Crypto Price Daemon - 定期从 Coinbase API 获取加密货币价格并更新到 Redis
# 缓存策略：缓存设置为"永不过期"，完全依赖守护进程定时刷新来保持数据最新
# Author: jizhejiang
# Date: 2025-08-10
# Modified: 2025-08-11 - 更新为使用Coinbase prices端点
#

# 配置
PID_FILE="/tmp/crypto_price_daemon.pid"
LOG_FILE="/tmp/crypto_price_daemon.log"
INTERVAL=30  # 更新间隔（秒）
DEFAULT_COINS="BTC"  # 默认币种

# Redis 配置
REDIS_HOST="${REDIS_HOST:-localhost}"
REDIS_PORT="${REDIS_PORT:-6379}"
REDIS_DB="${REDIS_DB:-0}"

# Coinbase API 配置
COINBASE_API_URL="https://api.coinbase.com/v2/prices"

# 日志函数
log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" | tee -a "$LOG_FILE"
}

# 错误处理
error_exit() {
    log "ERROR: $1"
    cleanup
    exit 1
}

# 清理函数
cleanup() {
    log "正在清理..."
    if [ -f "$PID_FILE" ]; then
        trash "$PID_FILE" 2>/dev/null || rm -f "$PID_FILE"
        log "PID 文件已删除"
    fi
}

# 信号处理
handle_sigterm() {
    log "收到 SIGTERM 信号，正在优雅退出..."
    cleanup
    exit 0
}

# 检查依赖
check_dependencies() {
    local deps=("curl" "redis-cli" "jq")
    for dep in "${deps[@]}"; do
        if ! command -v "$dep" &> /dev/null; then
            error_exit "缺少依赖: $dep，请先安装"
        fi
    done
    
    # 检查 trash 命令，如果不存在则使用 rm 作为备选
    if ! command -v trash &> /dev/null; then
        log "警告: trash 命令不可用，将使用 rm 作为备选"
        trash() { rm -f "$@"; }
    fi
}

# 检查 Redis 连接
check_redis() {
    if ! redis-cli -h "$REDIS_HOST" -p "$REDIS_PORT" -n "$REDIS_DB" ping &> /dev/null; then
        error_exit "无法连接到 Redis 服务器 ($REDIS_HOST:$REDIS_PORT)"
    fi
    log "Redis 连接正常"
}

# 防止重复启动
check_running() {
    if [ -f "$PID_FILE" ]; then
        OLD_PID=$(cat "$PID_FILE")
        if ps -p "$OLD_PID" > /dev/null 2>&1; then
            error_exit "守护进程已在运行 (PID: $OLD_PID)"
        else
            log "清理过期的 PID 文件"
            trash "$PID_FILE" 2>/dev/null || rm -f "$PID_FILE"
        fi
    fi
}

# 获取单个币种价格
fetch_coin_price() {
    local coin="$1"
    local url="${COINBASE_API_URL}/${coin}-USD/spot"
    local response
    local price
    local timestamp
    
    log "正在获取 ${coin} 价格..."
    
    response=$(curl -s -X GET "$url" \
        -H "Accept: application/json" \
        -H "User-Agent: CryptoPriceDaemon/1.0" \
        --connect-timeout 10 \
        --max-time 30)
    
    if [ $? -ne 0 ]; then
        log "ERROR: 获取 ${coin} 价格失败 - 网络请求错误"
        return 1
    fi
    
    # 检查 API 响应
    if echo "$response" | jq -e '.errors' > /dev/null 2>&1; then
        local error_msg=$(echo "$response" | jq -r '.errors[0].message // "Unknown error"')
        log "ERROR: Coinbase API 错误 - $error_msg"
        return 1
    fi
    
    # 提取 USD 价格
    price=$(echo "$response" | jq -r ".data.amount // null")
    
    if [ "$price" == "null" ] || [ -z "$price" ]; then
        log "ERROR: 无法解析 ${coin} 的 USD 价格"
        return 1
    fi
    
    # 获取当前时间戳
    timestamp=$(date +%s)
    
    # 更新 Redis
    update_redis "$coin" "$price" "$timestamp"
    
    return 0
}

# 更新 Redis
update_redis() {
    local coin="$1"
    local price="$2"
    local timestamp="$3"
    
    # 使用 pipeline 批量更新以提高性能
    {
        echo "SET price:${coin} ${price}"
        echo "SET price:${coin}:ts ${timestamp}"
        # 缓存永不过期，依赖守护进程定时刷新
        # 如需设置过期时间作为保险，可取消下面注释
        # echo "EXPIRE price:${coin} 3600"  # 1小时过期（可选）
        # echo "EXPIRE price:${coin}:ts 3600"
    } | redis-cli -h "$REDIS_HOST" -p "$REDIS_PORT" -n "$REDIS_DB" --pipe > /dev/null 2>&1
    
    if [ $? -eq 0 ]; then
        log "成功更新 ${coin}: \$${price} (时间戳: ${timestamp})"
    else
        log "ERROR: 更新 Redis 失败 - ${coin}"
        return 1
    fi
}

# 获取所有币种价格
fetch_all_prices() {
    local coins=("$@")
    local success_count=0
    local total_count=${#coins[@]}
    
    for coin in "${coins[@]}"; do
        if fetch_coin_price "$coin"; then
            ((success_count++))
        fi
        # 避免请求过快
        sleep 0.5
    done
    
    log "价格更新完成: ${success_count}/${total_count} 成功"
}

# 主循环
main_loop() {
    local coins=("$@")
    
    log "开始监控币种: ${coins[*]}"
    log "更新间隔: ${INTERVAL} 秒"
    
    while true; do
        fetch_all_prices "${coins[@]}"
        
        # 等待下一次更新
        log "等待 ${INTERVAL} 秒后进行下次更新..."
        sleep "$INTERVAL"
    done
}

# 显示使用帮助
show_help() {
    cat << EOF
使用方法: $0 [选项] [币种1] [币种2] ...

选项:
    -h, --help      显示此帮助信息
    -d, --daemon    以守护进程模式运行（后台运行）
    -s, --stop      停止运行中的守护进程
    -l, --log       显示日志文件内容
    
币种参数:
    指定要监控的币种代码（如: BTC ETH USDT）
    如果不指定，默认监控: $DEFAULT_COINS
    
环境变量:
    REDIS_HOST      Redis 服务器地址（默认: localhost）
    REDIS_PORT      Redis 端口（默认: 6379）
    REDIS_DB        Redis 数据库编号（默认: 0）
    
示例:
    $0 BTC ETH              # 前台运行，监控 BTC 和 ETH
    $0 -d BTC ETH USDT      # 后台运行，监控多个币种
    $0 -s                   # 停止守护进程
    $0 -l                   # 查看日志
EOF
}

# 停止守护进程
stop_daemon() {
    if [ -f "$PID_FILE" ]; then
        PID=$(cat "$PID_FILE")
        if ps -p "$PID" > /dev/null 2>&1; then
            log "正在停止守护进程 (PID: $PID)..."
            kill -TERM "$PID"
            sleep 2
            if ps -p "$PID" > /dev/null 2>&1; then
                log "强制停止守护进程..."
                kill -9 "$PID"
            fi
            log "守护进程已停止"
        else
            log "守护进程未运行"
        fi
        trash "$PID_FILE" 2>/dev/null || rm -f "$PID_FILE"
    else
        log "守护进程未运行（PID 文件不存在）"
    fi
}

# 主函数
main() {
    local daemon_mode=false
    local coins=()
    
    # 解析参数
    while [[ $# -gt 0 ]]; do
        case $1 in
            -h|--help)
                show_help
                exit 0
                ;;
            -d|--daemon)
                daemon_mode=true
                shift
                ;;
            -s|--stop)
                stop_daemon
                exit 0
                ;;
            -l|--log)
                if [ -f "$LOG_FILE" ]; then
                    tail -f "$LOG_FILE"
                else
                    echo "日志文件不存在: $LOG_FILE"
                fi
                exit 0
                ;;
            -*)
                echo "未知选项: $1"
                show_help
                exit 1
                ;;
            *)
                coins+=("$1")
                shift
                ;;
        esac
    done
    
    # 如果没有指定币种，使用默认值
    if [ ${#coins[@]} -eq 0 ]; then
        IFS=' ' read -ra coins <<< "$DEFAULT_COINS"
    fi
    
    # 转换为大写
    for i in "${!coins[@]}"; do
        coins[$i]=$(echo "${coins[$i]}" | tr '[:lower:]' '[:upper:]')
    done
    
    # 设置信号处理
    trap handle_sigterm SIGTERM SIGINT
    
    # 检查依赖和连接
    check_dependencies
    check_redis
    check_running
    
    # 写入 PID 文件
    echo $$ > "$PID_FILE"
    log "守护进程启动 (PID: $$)"
    
    # 根据模式运行
    if [ "$daemon_mode" = true ]; then
        log "以守护进程模式运行"
        
        # 使用 nohup 真正在后台运行，完全脱离终端
        # 创建一个新的 shell 脚本来运行主循环
        cat > /tmp/daemon_runner_$$.sh <<DAEMON_SCRIPT
#!/bin/bash
# 临时守护进程运行脚本

# 重定向输出到日志
exec >> "$LOG_FILE" 2>&1

# 设置环境变量
export REDIS_HOST="$REDIS_HOST"
export REDIS_PORT="$REDIS_PORT"
export REDIS_DB="$REDIS_DB"
export COINBASE_API_URL="$COINBASE_API_URL"
export INTERVAL="$INTERVAL"

# 写入PID
echo \$\$ > "$PID_FILE"

# 信号处理
trap 'echo "[\$(date +%Y-%m-%d\ %H:%M:%S)] 收到终止信号，正在退出..."; rm -f "$PID_FILE"; exit 0' SIGTERM SIGINT

# 导入必要的函数
$(declare -f log)
$(declare -f fetch_coin_price)
$(declare -f update_redis)
$(declare -f fetch_all_prices)

# 主循环
echo "[\$(date '+%Y-%m-%d %H:%M:%S')] 守护进程已启动 (PID: \$\$)"
echo "[\$(date '+%Y-%m-%d %H:%M:%S')] 开始监控币种: ${coins[*]}"
echo "[\$(date '+%Y-%m-%d %H:%M:%S')] 更新间隔: $INTERVAL 秒"

while true; do
    fetch_all_prices ${coins[@]}
    echo "[\$(date '+%Y-%m-%d %H:%M:%S')] 等待 $INTERVAL 秒后进行下次更新..."
    sleep $INTERVAL
done
DAEMON_SCRIPT
        
        # 使脚本可执行
        chmod +x /tmp/daemon_runner_$$.sh
        
        # 使用 nohup 在后台运行
        nohup /tmp/daemon_runner_$$.sh </dev/null >/dev/null 2>&1 &
        
        # 获取后台进程PID
        DAEMON_PID=$!
        
        # 等待一下确保进程启动
        sleep 1
        
        # 更新PID文件
        echo "$DAEMON_PID" > "$PID_FILE"
        
        log "守护进程已在后台运行，PID: $DAEMON_PID"
        log "使用 '$0 -s' 停止守护进程"
        log "使用 '$0 -l' 查看日志"
        
        # 清理临时脚本
        rm -f /tmp/daemon_runner_$$.sh
    else
        # 前台运行
        main_loop "${coins[@]}"
    fi
}

# 运行主函数
main "$@"
