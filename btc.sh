#!/bin/bash

# Author: jizhejiang
# Date: 2025-08-10
#
# BTC 价格查询脚本
# 依赖：Redis（可选，用于缓存）
# 
# 使用示例：
#   ./btc.sh                    # 获取当前 BTC 价格
#   time ./btc.sh               # 测试响应时间
#   ./btc.sh && ./btc.sh        # 测试缓存（第二次应该更快）
#
# Redis 缓存说明：
# - 缓存键：price:BTC（价格），price:BTC:ts（时间戳）
# - 缓存有效期：30秒
# - Redis 不可用时自动降级到直接 API 调用
#
# 引入通用函数库
source "$(dirname "$0")/crypto_common.sh"

# 调用通用函数并显示价格
echo "₿: \$$(get_crypto_price BTC)"
