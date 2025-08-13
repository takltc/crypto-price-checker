# 加密货币价格查询工具

一个简单的 Shell 脚本集合，用于查询加密货币价格，支持 Redis 缓存。

## 概述

本项目提供了一系列 Shell 脚本，用于从 Coinbase API 获取加密货币价格，并可选择使用 Redis 缓存来提高性能。脚本支持 BTC 和 LTC 价格查询，并包含一个守护进程，可定期更新 Redis 中的价格。

## 脚本说明

### 主要查询脚本

- `btc.sh`：获取当前比特币 (BTC) 价格
- `ltc.sh`：获取当前莱特币 (LTC) 价格

这两个脚本会优先尝试从 Redis 缓存中获取价格，如果 Redis 不可用，则会回退到直接 API 调用。

### 辅助脚本

- `crypto_common.sh`：所有脚本使用的共享函数库
- `crypto_price_daemon.sh`：定期更新加密货币价格的守护进程脚本
- `update_price_redis.sh`：手动更新 Redis 中加密货币价格的脚本

## 使用方法

### 基本价格查询

```bash
# 获取 BTC 价格
./btc.sh

# 获取 LTC 价格
./ltc.sh
```

### 测试缓存性能

```bash
# 测试响应时间
time ./btc.sh

# 测试缓存（第二次调用应该更快）
./btc.sh && ./btc.sh
```

### 使用守护进程

```bash
# 启动守护进程，每 30 秒更新一次 BTC 和 LTC 价格
./crypto_price_daemon.sh -d BTC LTC

# 停止守护进程
./crypto_price_daemon.sh -s

# 查看守护进程日志
./crypto_price_daemon.sh -l
```

### 手动更新价格

```bash
# 更新所有支持的币种价格
./update_price_redis.sh

# 更新特定币种的价格
./update_price_redis.sh BTC
```

## Redis 集成

脚本使用 Redis 进行缓存，键名结构如下：

- `price:BTC` - 当前 BTC 价格
- `price:BTC:ts` - 上次 BTC 价格更新的时间戳
- `price:LTC` - 当前 LTC 价格
- `price:LTC:ts` - 上次 LTC 价格更新的时间戳

当 Redis 不可用时，脚本会自动回退到直接 API 调用。

## 依赖项

- `bash` - Shell 环境
- `curl` - 用于 API 请求
- `redis-cli` - 用于 Redis 操作（可选，用于缓存）
- `jq` - 用于守护进程脚本中的 JSON 解析（可选）
- `trash` - 用于安全删除文件（可选，会回退到 `rm`）

## 配置

守护进程脚本支持通过环境变量配置 Redis：

- `REDIS_HOST` - Redis 服务器主机（默认：localhost）
- `REDIS_PORT` - Redis 服务器端口（默认：6379）
- `REDIS_DB` - Redis 数据库编号（默认：0）

## 许可证

MIT 许可证