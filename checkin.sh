#!/bin/bash

# ============================================
# 多站点每日签到脚本
# 支持Cookie签到、Cloudflare cf_clearance
# 支持Telegram消息通知
# 配置文件: config.json
# ============================================

# 脚本所在目录
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="${SCRIPT_DIR}/config.json"

# 签到结果汇总
RESULT_MSG=""
SEPARATOR="━━━━━━━━━━━━━━━━━━━━"

# 默认User-Agent
DEFAULT_UA="Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"

# 日志函数
log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1"
}

# 检查jq是否安装
check_jq() {
    if ! command -v jq &> /dev/null; then
        log "错误: 需要安装jq来解析JSON配置文件"
        log "安装方法:"
        log "  Ubuntu/Debian: sudo apt-get install jq"
        log "  CentOS/RHEL: sudo yum install jq"
        log "  macOS: brew install jq"
        log "  Windows: choco install jq 或 scoop install jq"
        exit 1
    fi
}

# 检查配置文件
check_config() {
    if [ ! -f "$CONFIG_FILE" ]; then
        log "错误: 配置文件不存在: $CONFIG_FILE"
        log "请创建config.json配置文件"
        exit 1
    fi

    # 验证JSON格式
    if ! jq empty "$CONFIG_FILE" 2>/dev/null; then
        log "错误: 配置文件JSON格式无效"
        exit 1
    fi
}

# 从配置文件读取Telegram配置
get_telegram_config() {
    TG_BOT_TOKEN=$(jq -r '.telegram.bot_token // empty' "$CONFIG_FILE")
    TG_CHAT_ID=$(jq -r '.telegram.chat_id // empty' "$CONFIG_FILE")
}

# 获取站点数量
get_site_count() {
    jq '.sites | length' "$CONFIG_FILE"
}

# 获取站点配置
get_site_config() {
    local index=$1
    local field=$2
    jq -r ".sites[$index].$field // empty" "$CONFIG_FILE"
}

# 添加结果到汇总消息
add_result() {
    local site_name="$1"
    local user_id="$2"
    local status="$3"
    local message="$4"

    if [ -n "$RESULT_MSG" ]; then
        RESULT_MSG="${RESULT_MSG}\n${SEPARATOR}\n"
    fi

    local user_info=""
    if [ -n "$user_id" ]; then
        user_info="\n用户: ${user_id}"
    fi

    RESULT_MSG="${RESULT_MSG}📌 ${site_name}${user_info}\n状态: ${status}\n${message}"
}

# 检查Cookie是否包含cf_clearance
has_cf_clearance() {
    local cookie="$1"
    if [[ "$cookie" == *"cf_clearance"* ]]; then
        return 0
    fi
    return 1
}

# 执行签到请求
do_checkin() {
    local site_name="$1"
    local url="$2"
    local cookie="$3"
    local user_id="$4"
    local user_agent="$5"
    local method="${6:-POST}"
    local content_type="${7:-application/json}"
    local request_body="${8:-}"

    log "正在签到: $site_name (用户: $user_id)"

    # 使用默认UA如果未指定
    if [ -z "$user_agent" ]; then
        user_agent="$DEFAULT_UA"
    fi

    # 构建curl命令
    local curl_opts=(
        -s
        -w "\n%{http_code}"
        -X "$method"
        -H "Cookie: $cookie"
        -H "User-Agent: $user_agent"
        --connect-timeout 30
        --max-time 60
    )

    # 如果有cf_clearance，添加额外的headers模拟真实浏览器
    if has_cf_clearance "$cookie"; then
        log "检测到cf_clearance，使用增强请求头"
        curl_opts+=(
            -H "Accept: application/json, text/plain, */*"
            -H "Accept-Language: zh-CN,zh;q=0.9,en;q=0.8"
            -H "Accept-Encoding: gzip, deflate, br"
            -H "Connection: keep-alive"
            -H "Sec-Ch-Ua: \"Not_A Brand\";v=\"8\", \"Chromium\";v=\"120\", \"Google Chrome\";v=\"120\""
            -H "Sec-Ch-Ua-Mobile: ?0"
            -H "Sec-Ch-Ua-Platform: \"Windows\""
            -H "Sec-Fetch-Dest: empty"
            -H "Sec-Fetch-Mode: cors"
            -H "Sec-Fetch-Site: same-origin"
        )
    fi

    # 添加Content-Type（如果有）
    if [ -n "$content_type" ]; then
        curl_opts+=(-H "Content-Type: $content_type")
    fi

    # 添加请求体（如果有）
    if [ -n "$request_body" ]; then
        curl_opts+=(-d "$request_body")
    fi

    # 执行请求
    local response
    response=$(curl "${curl_opts[@]}" "$url" 2>&1)

    # 分离响应体和状态码
    local http_code
    http_code=$(echo "$response" | tail -n1)
    local body
    body=$(echo "$response" | sed '$d')

    # 处理结果
    local status_icon
    local status_text

    case "$http_code" in
        200|201)
            status_icon="✅"
            status_text="成功"
            ;;
        403)
            status_icon="🚫"
            status_text="禁止访问(可能需要更新Cookie)"
            ;;
        401)
            status_icon="🔑"
            status_text="认证失败(Cookie已过期)"
            ;;
        5*)
            status_icon="⚠️"
            status_text="服务器错误($http_code)"
            ;;
        *)
            status_icon="❓"
            status_text="未知状态($http_code)"
            ;;
    esac

    log "$site_name 签到结果: $status_text"

    # 尝试解析JSON响应中的消息
    local msg_detail=""
    if [ -n "$body" ]; then
        # 尝试提取常见的消息字段
        local json_msg
        json_msg=$(echo "$body" | jq -r '.message // .msg // .data.message // .info // empty' 2>/dev/null)
        if [ -n "$json_msg" ] && [ "$json_msg" != "null" ]; then
            msg_detail="消息: $json_msg"
        fi
    fi

    if [ -z "$msg_detail" ] && [ -n "$body" ]; then
        # 截取响应的前200个字符
        msg_detail="响应: ${body:0:200}"
    fi

    add_result "$site_name" "$user_id" "${status_icon} ${status_text}" "$msg_detail"
}

# 发送Telegram通知
send_telegram() {
    local message="$1"

    if [ -z "$TG_BOT_TOKEN" ] || [ -z "$TG_CHAT_ID" ]; then
        log "Telegram配置未设置，跳过通知"
        return 1
    fi

    log "发送Telegram通知..."

    local title="📅 每日签到报告"
    local time_str="⏰ $(date '+%Y-%m-%d %H:%M:%S')"
    local full_message="${title}\n${time_str}\n${SEPARATOR}\n${message}"

    local response
    response=$(curl -s -X POST \
        "https://api.telegram.org/bot${TG_BOT_TOKEN}/sendMessage" \
        -H "Content-Type: application/json" \
        -d "{
            \"chat_id\": \"${TG_CHAT_ID}\",
            \"text\": \"$(echo -e "$full_message")\",
            \"parse_mode\": \"HTML\",
            \"disable_web_page_preview\": true
        }" 2>&1)

    if echo "$response" | grep -q '"ok":true'; then
        log "Telegram通知发送成功"
        return 0
    else
        log "Telegram通知发送失败: $response"
        return 1
    fi
}

# 主函数
main() {
    log "========== 开始每日签到 =========="

    # 检查依赖
    check_jq
    check_config

    # 读取Telegram配置
    get_telegram_config

    # 获取站点数量
    local site_count
    site_count=$(get_site_count)

    if [ "$site_count" -eq 0 ]; then
        log "错误: 配置文件中没有站点"
        exit 1
    fi

    log "共有 $site_count 个站点配置"

    local enabled_count=0

    # 遍历所有站点进行签到
    for ((i=0; i<site_count; i++)); do
        # 检查是否启用
        local enabled
        enabled=$(get_site_config $i "enabled")
        if [ "$enabled" != "true" ]; then
            local skip_name
            skip_name=$(get_site_config $i "name")
            log "跳过禁用的站点: $skip_name"
            continue
        fi

        ((enabled_count++))

        # 读取站点配置
        local site_name url cookie user_id user_agent method content_type body
        site_name=$(get_site_config $i "name")
        url=$(get_site_config $i "url")
        cookie=$(get_site_config $i "cookie")
        user_id=$(get_site_config $i "user_id")
        user_agent=$(get_site_config $i "user_agent")
        method=$(get_site_config $i "method")
        content_type=$(get_site_config $i "content_type")
        body=$(get_site_config $i "body")

        # 验证必要字段
        if [ -z "$site_name" ] || [ -z "$url" ] || [ -z "$cookie" ]; then
            log "警告: 站点配置不完整，跳过索引 $i"
            continue
        fi

        # 设置默认值
        method="${method:-POST}"

        # 执行签到
        do_checkin "$site_name" "$url" "$cookie" "$user_id" "$user_agent" "$method" "$content_type" "$body"

        # 间隔一下，避免请求过快
        sleep 2
    done

    if [ "$enabled_count" -eq 0 ]; then
        log "没有启用的站点"
        exit 0
    fi

    log "========== 签到完成 =========="

    # 发送汇总通知
    if [ -n "$RESULT_MSG" ]; then
        echo ""
        echo "========== 签到结果汇总 =========="
        echo -e "$RESULT_MSG"
        echo "=================================="

        # 发送Telegram通知
        send_telegram "$RESULT_MSG"
    fi
}

# 显示帮助信息
show_help() {
    cat << EOF
多站点每日签到脚本

用法: $0 [选项]

选项:
    -h, --help      显示帮助信息
    -t, --test      测试Telegram通知
    -c, --config    显示当前配置文件路径
    -v, --validate  验证配置文件

配置文件: config.json (与脚本同目录)

配置文件格式:
{
    "telegram": {
        "bot_token": "你的Bot Token",
        "chat_id": "你的Chat ID"
    },
    "sites": [
        {
            "name": "站点名称",
            "url": "https://example.com/api/checkin",
            "cookie": "session=xxx; cf_clearance=yyy",
            "user_id": "用户ID",
            "user_agent": "自定义UA (可选)",
            "method": "POST",
            "content_type": "application/json",
            "body": "",
            "enabled": true
        }
    ]
}

字段说明:
    name         - 站点显示名称
    url          - 签到API地址
    cookie       - 完整Cookie字符串 (支持cf_clearance)
    user_id      - 用户ID (用于显示)
    user_agent   - 自定义User-Agent (可选，留空使用默认)
    method       - 请求方法 GET/POST (默认POST)
    content_type - Content-Type (默认application/json)
    body         - POST请求体 (可选)
    enabled      - 是否启用 true/false

注意:
    - 需要安装jq来解析JSON配置
    - 支持包含cf_clearance的Cookie (Cloudflare验证)
    - 所有签到结果会汇总到一条Telegram消息中
    - 设置enabled为false可临时禁用某个站点
EOF
}

# 测试Telegram通知
test_telegram() {
    check_jq
    check_config
    get_telegram_config

    RESULT_MSG="🧪 这是一条测试消息\n站点: 测试站点\n用户: test_user\n状态: ✅ 成功"
    send_telegram "$RESULT_MSG"
}

# 验证配置文件
validate_config() {
    check_jq
    check_config

    log "配置文件验证通过: $CONFIG_FILE"

    local site_count
    site_count=$(get_site_count)
    log "站点数量: $site_count"

    for ((i=0; i<site_count; i++)); do
        local name enabled
        name=$(get_site_config $i "name")
        enabled=$(get_site_config $i "enabled")
        log "  [$i] $name (enabled: $enabled)"
    done
}

# 解析命令行参数
case "$1" in
    -h|--help)
        show_help
        exit 0
        ;;
    -t|--test)
        test_telegram
        exit $?
        ;;
    -c|--config)
        echo "配置文件路径: $CONFIG_FILE"
        exit 0
        ;;
    -v|--validate)
        validate_config
        exit 0
        ;;
    *)
        main
        ;;
esac
