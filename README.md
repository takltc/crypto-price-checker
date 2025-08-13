# Crypto Price Checker

A simple shell script collection for checking cryptocurrency prices with Redis caching support.

## Overview

This project provides shell scripts to fetch cryptocurrency prices from the Coinbase API with optional Redis caching for improved performance. The scripts support BTC and LTC price queries, with a daemon process that can periodically update prices in Redis.

## Scripts

### Main Query Scripts

- `btc.sh`: Get current Bitcoin (BTC) price
- `ltc.sh`: Get current Litecoin (LTC) price

Both scripts will try to retrieve prices from Redis cache first, and fall back to direct API calls if Redis is unavailable.

### Supporting Scripts

- `crypto_common.sh`: Shared functions library used by all scripts
- `crypto_price_daemon.sh`: Daemon script that periodically updates cryptocurrency prices in Redis
- `update_price_redis.sh`: Script to manually update cryptocurrency prices in Redis

## Usage

### Basic Price Queries

```bash
# Get BTC price
./btc.sh

# Get LTC price
./ltc.sh
```

### Testing Cache Performance

```bash
# Test response time
time ./btc.sh

# Test cache (second call should be faster)
./btc.sh && ./btc.sh
```

### Using the Daemon

```bash
# Start daemon to update BTC and LTC prices every 30 seconds
./crypto_price_daemon.sh -d BTC LTC

# Stop the daemon
./crypto_price_daemon.sh -s

# View daemon logs
./crypto_price_daemon.sh -l
```

### Manual Price Updates

```bash
# Update prices for all supported coins
./update_price_redis.sh

# Update price for a specific coin
./update_price_redis.sh BTC
```

## Redis Integration

The scripts use Redis for caching with the following key structure:

- `price:BTC` - Current BTC price
- `price:BTC:ts` - Timestamp of last BTC price update
- `price:LTC` - Current LTC price
- `price:LTC:ts` - Timestamp of last LTC price update

When Redis is unavailable, the scripts automatically fall back to direct API calls.

## Dependencies

- `bash` - Shell environment
- `curl` - For API requests
- `redis-cli` - For Redis operations (optional, for caching)
- `jq` - For JSON parsing in the daemon script (optional)
- `trash` - For safe file deletion (optional, falls back to `rm`)

## Configuration

The daemon script supports environment variables for Redis configuration:

- `REDIS_HOST` - Redis server host (default: localhost)
- `REDIS_PORT` - Redis server port (default: 6379)
- `REDIS_DB` - Redis database number (default: 0)

## License

MIT License