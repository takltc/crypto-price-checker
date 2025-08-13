#!/bin/bash

# 通用函数库：加密货币价格获取
# Author: jizhejiang
# Date: 2025-08-10
# Modified: 2025-08-10 - 删除异步更新机制，改为同步模式
#
# Redis 依赖说明：
# - 本脚本使用 Redis 作为缓存层来提高性能
# - Redis 不是强制依赖，脚本会自动降级处理
# - Redis 键名规则：
#   * 价格: price:{COIN}
#
# 缓存策略：
# 1. 第一次调用（无缓存）：同步调用 API 获取价格
# 2. 缓存存在：直接从内存（Redis）返回缓存值
# 3. Redis 不可用时降级为同步模式

# ==================== Redis 连接初始化模块 ====================
# Author: jizhejiang
# Date: 2025-08-10
# 功能：一次性检测 Redis 连接状态并缓存结果，确保并发安全
#
# 实现策略：
# 1. 使用临时文件作为跨进程共享的缓存
# 2. 使用文件锁确保并发安全
# 3. 缓存结果有效期为 5 分钟
# 4. 只在脚本加载时执行一次检测
# ================================================================

# Redis 状态缓存文件和锁文件
REDIS_STATE_FILE="/tmp/redis_state_cache_$$"
REDIS_STATE_GLOBAL="/tmp/redis_state_global"
REDIS_CHECK_LOCK="/tmp/redis_check.lock"
REDIS_STATE_TTL=300  # 缓存有效期 5 分钟

# 守护进程相关配置
DAEMON_PID_FILE="/tmp/crypto_price_daemon.pid"
DAEMON_CHECK_FILE="/tmp/daemon_check_cache"
DAEMON_CHECK_TTL=60  # 守护进程检查缓存有效期 60 秒
DAEMON_SCRIPT="$(dirname "$0")/crypto_price_daemon.sh"

# 初始化 Redis 连接状态函数
init_redis_connection() {
    local current_time=$(date +%s)
    
    # 首先尝试读取全局缓存
    if [ -f "$REDIS_STATE_GLOBAL" ]; then
        local cache_data=$(cat "$REDIS_STATE_GLOBAL" 2>/dev/null)
        if [ -n "$cache_data" ]; then
            local cached_state=$(echo "$cache_data" | cut -d':' -f1)
            local cached_time=$(echo "$cache_data" | cut -d':' -f2)
            
            # 检查缓存是否过期
            if [ -n "$cached_time" ]; then
                local age=$((current_time - cached_time))
                if [ $age -lt $REDIS_STATE_TTL ]; then
                    # 缓存有效，直接使用
                    REDIS_AVAILABLE="$cached_state"
                    return
                fi
            fi
        fi
    fi
    
    # 缓存无效或不存在，需要重新检测
    # 使用锁文件确保并发安全
    local lock_acquired=false
    local max_wait=5
    local wait_count=0
    
    while [ $wait_count -lt $max_wait ]; do
        # 尝试获取锁（原子操作）
        if (set -C; echo $$ > "$REDIS_CHECK_LOCK") 2>/dev/null; then
            lock_acquired=true
            break
        fi
        
        # 等待 0.1 秒后重试
        sleep 0.1
        wait_count=$((wait_count + 1))
        
        # 再次检查全局缓存（可能其他进程已更新）
        if [ -f "$REDIS_STATE_GLOBAL" ]; then
            local cache_data=$(cat "$REDIS_STATE_GLOBAL" 2>/dev/null)
            if [ -n "$cache_data" ]; then
                local cached_state=$(echo "$cache_data" | cut -d':' -f1)
                local cached_time=$(echo "$cache_data" | cut -d':' -f2)
                
                if [ -n "$cached_time" ]; then
                    local age=$((current_time - cached_time))
                    if [ $age -lt $REDIS_STATE_TTL ]; then
                        REDIS_AVAILABLE="$cached_state"
                        return
                    fi
                fi
            fi
        fi
    done
    
    if [ "$lock_acquired" = true ]; then
        # 获得锁，执行实际的 Redis 检测
        REDIS_AVAILABLE=false
        if command -v redis-cli > /dev/null 2>&1; then
            if redis-cli ping > /dev/null 2>&1; then
                REDIS_AVAILABLE=true
            fi
        fi
        
        # 更新全局缓存
        echo "${REDIS_AVAILABLE}:${current_time}" > "$REDIS_STATE_GLOBAL"
        
        # 释放锁
        trash "$REDIS_CHECK_LOCK" 2>/dev/null
    else
        # 无法获取锁，使用保守默认值
        REDIS_AVAILABLE=false
    fi
}

# 清理函数（脚本退出时清理临时文件）
cleanup_redis_state() {
    trash "$REDIS_STATE_FILE" 2>/dev/null
    # 注意：不清理全局缓存文件和守护进程缓存，让其他进程可以使用
}

# 注册清理函数
trap cleanup_redis_state EXIT

# ==================== 守护进程管理模块 ====================
# Author: jizhejiang
# Date: 2025-08-10
# 功能：自动启动价格更新守护进程，确保守护进程常驻
#
# 实现策略：
# 1. 使用缓存文件避免频繁检测（60秒内只检测一次）
# 2. 检测 PID 文件并验证进程存活性
# 3. 只在 Redis 可用时启动守护进程
# 4. 使用 nohup 确保守护进程后台运行
# ================================================================

# 启动价格更新守护进程
start_price_daemon() {
    # 只在 Redis 可用时才启动守护进程
    if [ "$REDIS_AVAILABLE" != true ]; then
        # echo "[DEBUG] Redis 不可用，跳过守护进程启动" >&2
        return
    fi
    
    # 检查守护进程脚本是否存在
    if [ ! -f "$DAEMON_SCRIPT" ]; then
        # echo "[DEBUG] 守护进程脚本不存在: $DAEMON_SCRIPT" >&2
        return
    fi
    
    local current_time=$(date +%s)
    
    # 检查缓存，避免频繁检测
    if [ -f "$DAEMON_CHECK_FILE" ]; then
        local last_check=$(cat "$DAEMON_CHECK_FILE" 2>/dev/null)
        if [ -n "$last_check" ]; then
            local age=$((current_time - last_check))
            if [ $age -lt $DAEMON_CHECK_TTL ]; then
                # echo "[DEBUG] 守护进程检查缓存有效，跳过检测" >&2
                return
            fi
        fi
    fi
    
    # 检测守护进程是否已经在运行
    local daemon_running=false
    if [ -f "$DAEMON_PID_FILE" ]; then
        local daemon_pid=$(cat "$DAEMON_PID_FILE" 2>/dev/null)
        if [ -n "$daemon_pid" ]; then
            # 验证进程是否真的存在
            if ps -p "$daemon_pid" > /dev/null 2>&1; then
                daemon_running=true
                # echo "[DEBUG] 守护进程已在运行 (PID: $daemon_pid)" >&2
            else
                # PID 文件存在但进程不存在，清理过期的 PID 文件
                trash "$DAEMON_PID_FILE" 2>/dev/null
                # echo "[DEBUG] 清理过期的守护进程 PID 文件" >&2
            fi
        fi
    fi
    
    # 如果守护进程未运行，启动它
    if [ "$daemon_running" = false ]; then
        # echo "[DEBUG] 启动价格更新守护进程..." >&2
        
        # 直接调用守护进程脚本，让它自己管理后台运行和 PID 文件
        # 守护进程脚本会自己处理 nohup 和 disown
        "$DAEMON_SCRIPT" -d BTC LTC >> /tmp/crypto_price_daemon.log 2>&1
        
        # 等待一小段时间让守护进程完成初始化
        sleep 1
        
        # 验证守护进程是否成功启动（通过检查 PID 文件）
        if [ -f "$DAEMON_PID_FILE" ]; then
            local new_pid=$(cat "$DAEMON_PID_FILE" 2>/dev/null)
            if [ -n "$new_pid" ] && ps -p "$new_pid" > /dev/null 2>&1; then
                # echo "[DEBUG] 守护进程启动成功 (PID: $new_pid)" >&2
                :
            else
                # echo "[ERROR] 守护进程启动失败" >&2
                :
            fi
        else
            # echo "[ERROR] 守护进程启动失败（无 PID 文件）" >&2
            :
        fi
    fi
    
    # 更新检查缓存
    echo "$current_time" > "$DAEMON_CHECK_FILE"
}

# ==================== 初始化执行 ====================
# 在脚本加载时执行一次 Redis 连接检测
REDIS_AVAILABLE=false
init_redis_connection

# 输出初始化结果（用于调试，生产环境可注释）
# echo "[DEBUG] Redis initialization complete: REDIS_AVAILABLE=$REDIS_AVAILABLE" >&2

# 在 Redis 检测完成后，自动启动守护进程
start_price_daemon

# 获取加密货币价格的通用函数
# 参数：$1 - 币种代码（如 BTC, LTC）
# 返回：价格字符串或 N/A
get_crypto_price() {
    local coin="${1:-BTC}"
    local price_key="price:${coin}"
    
    # 使用全局变量 REDIS_AVAILABLE，避免每次调用都 ping
    if [ "$REDIS_AVAILABLE" = true ]; then
        # 简单地获取缓存价格
        local cached_price
        cached_price=$(redis-cli --raw GET "$price_key" 2>/dev/null)
        
        # 如果缓存存在，直接返回（不再检查时间戳）
        if [ -n "$cached_price" ] && [ "$cached_price" != "(nil)" ]; then
            echo "$cached_price"
            return
        fi
        # 缓存不存在，继续执行同步获取
    fi
    
    # 回退逻辑：第一次调用或 Redis 不可用时，同步获取价格
    local price=""
    local retry_count=3
    local retry_delay=1
    
    for ((i=1; i<=retry_count; i++)); do
        price=$(curl -s --connect-timeout 5 --max-time 10 "https://api.coinbase.com/v2/prices/${coin}-USD/spot" 2>/dev/null | grep -o '"amount":"[^"]*"' | grep -o '[0-9.]*')
        
        if [ -n "$price" ]; then
            break
        fi
        
        # 如果不是最后一次重试，等待后继续
        if [ $i -lt $retry_count ]; then
            sleep $retry_delay
        fi
    done
    
    # 如果成功获取价格
    if [ -n "$price" ]; then
        # 只有在 Redis 可用时才更新缓存
        if [ "$REDIS_AVAILABLE" = true ]; then
            # 简单地设置缓存价格
            redis-cli --raw SET "$price_key" "$price" > /dev/null 2>&1
        fi
        echo "$price"
    else
        # API 请求失败，尝试调用其他同步刷新脚本作为最后的回退
        # 例如：如果存在 update_price_redis.sh，可以尝试调用它
        if [ -f "./update_price_redis.sh" ]; then
            ./update_price_redis.sh "$coin" > /dev/null 2>&1
            # 再次尝试从缓存读取
            if [ "$REDIS_AVAILABLE" = true ]; then
                local fallback_price=$(redis-cli --raw GET "$price_key" 2>/dev/null)
                if [ -n "$fallback_price" ] && [ "$fallback_price" != "(nil)" ]; then
                    echo "$fallback_price"
                    return
                fi
            fi
        fi
        echo "N/A"
    fi
}
