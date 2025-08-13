#!/bin/bash

# Redis 价格更新脚本
# 用于将加密货币价格存储到 Redis
# 使用方式：
#   ./update_price_redis.sh        # 更新 BTC 和 LTC
#   ./update_price_redis.sh BTC    # 只更新 BTC
#   ./update_price_redis.sh LTC    # 只更新 LTC

# 解析参数
TARGET_COIN="${1:-ALL}"

# 检查 Redis 是否可用
redis_available=false
if command -v redis-cli > /dev/null 2>&1; then
    if redis-cli ping > /dev/null 2>&1; then
        redis_available=true
        echo "✓ Redis 服务可用"
    else
        echo "⚠️  警告: 无法连接到 Redis 服务，将仅显示实时价格"
    fi
else
    echo "⚠️  警告: redis-cli 未安装，将仅显示实时价格"
fi

# 函数：更新指定币种的价格
update_coin_price() {
    local coin="$1"
    local price=""
    
    echo "正在获取 $coin 价格..."
    
    # 带重试机制获取价格
    for ((i=1; i<=3; i++)); do
        price=$(curl -s --connect-timeout 5 --max-time 10 "https://api.coinbase.com/v2/prices/${coin}-USD/spot" 2>/dev/null | grep -o '"amount":"[^"]*"' | grep -o '[0-9.]*')
        if [ -n "$price" ]; then
            break
        fi
        if [ $i -lt 3 ]; then
            echo "  重试获取 $coin 价格 ($i/3)..."
            sleep 1
        fi
    done
    
    if [ -z "$price" ]; then
        echo "⚠️  警告: 无法获取 $coin 价格"
        return 1
    else
        echo "✓ $coin 当前价格: \$$price"
        
        # 只有在 Redis 可用且价格获取成功时才更新
        if [ "$redis_available" = true ]; then
            # 获取当前时间戳
            local timestamp=$(date +%s)
            
            # 使用事务原子更新价格和时间戳
            (
                redis-cli MULTI
                redis-cli SET "price:$coin" "$price"
                redis-cli SET "price:$coin:ts" "$timestamp"
                redis-cli EXEC
            ) > /dev/null 2>&1
            
            echo "  已更新到 Redis (时间戳: $timestamp)"
        fi
        return 0
    fi
}

# 根据参数更新价格
if [ "$TARGET_COIN" = "ALL" ]; then
    # 更新 BTC
    update_coin_price "BTC"
    # 更新 LTC
    update_coin_price "LTC"
else
    # 更新指定的币种
    update_coin_price "$TARGET_COIN"
fi

# [已经在前面的函数中处理]

echo ""
if [ "$redis_available" = true ]; then
    echo "当前 Redis 中的价格数据："
    echo "=========================="
    
    # 显示要检查的币种
    if [ "$TARGET_COIN" = "ALL" ]; then
        coins=(BTC LTC)
    else
        coins=("$TARGET_COIN")
    fi
    
    for coin in "${coins[@]}"; do
        # 使用 MGET 批量获取
        values=$(redis-cli --raw MGET "price:$coin" "price:$coin:ts" 2>/dev/null)
        price=$(echo "$values" | sed -n '1p')
        ts=$(echo "$values" | sed -n '2p')
        
        if [ -n "$price" ] && [ "$price" != "(nil)" ]; then
            echo "$coin 价格: \$$price"
            if [ -n "$ts" ] && [ "$ts" != "(nil)" ]; then
                echo "$coin 更新时间: $(date -r $ts '+%Y-%m-%d %H:%M:%S' 2>/dev/null || echo '无效时间戳')"
            fi
        else
            echo "$coin 价格: 无缓存数据"
        fi
    done
else
    echo "Redis 不可用，无法显示缓存数据"
fi
