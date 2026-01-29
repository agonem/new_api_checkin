#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
AnyRouter 自动签到脚本
每天自动签到，签到结果通过 Telegram 推送

部署方式:
1. 将此脚本上传到服务器 (如 /opt/anyrouter/anyrouter_checkin.py)
2. 填写下方配置信息
3. 测试运行: python3 anyrouter_checkin.py
4. 添加 Cron 定时任务: crontab -e
   0 0 * * * /usr/bin/python3 /opt/anyrouter/anyrouter_checkin.py >> /opt/anyrouter/checkin.log 2>&1
   (注意: 0 0 是 UTC 时间，对应北京时间 08:00)
"""

import json
import logging
import urllib.request
import urllib.error
from typing import List, Tuple

# ==================== 配置区域 (请填写你的信息) ====================

# AnyRouter 签到地址（这里暂时填了佬友的，也可以填你自己的 AnyRouter 签到地址）
BASE_URL = "https://blog.zhx47.top/anyrouter"

# Telegram 配置 (获取方式见下方说明)
TG_BOT_TOKEN = ""  # 例: "123456789:ABCdefGHIjklMNOpqrsTUVwxyz"
TG_CHAT_ID = ""    # 例: "123456789"

# 账号 Cookie 列表 (每行一个，获取方式见下方说明)
COOKIES = [
    "",  # 账号1的Cookie
    "",  # 账号2的Cookie (可选)
    "",  # 账号3的Cookie (可选)
]

# ==================== 配置获取说明 ====================
"""
📌 如何获取 Cookie:
   1. 进anyrouter
   2. 按 F12 打开开发者工具
   3. 切换到 Network (网络) 标签
   4. 刷新页面
   5. 点击任意一个请求，在 Headers 中找到 Cookie
   6. 复制 session= 后面的值 (不包含 session= 这几个字)
   
   示例 Cookie 格式:
   MTc2NzMyODI0NXxEWDhFQVFMX2dBQUJFQUVRQUFEX2t2LUFBQVVHYzNSeWFXNW5EQVFBQW1sa0...

📌 如何获取 Telegram Bot Token:
   1. 在 Telegram 搜索 @BotFather
   2. 发送 /newbot
   3. 按提示输入机器人名称 (如: AnyRouter签到通知)
   4. 再输入机器人用户名 (必须以 bot 结尾，如: anyrouter_checkin_bot)
   5. 创建成功后会收到 Token，格式: 123456789:ABCdefGHIjklMNOpqrsTUVwxyz

📌 如何获取 Telegram Chat ID:
   1. 先给你创建的机器人发送任意消息 (如: hi)
   2. 访问: https://api.telegram.org/bot你的TOKEN/getUpdates
   3. 在返回的 JSON 中找到 "chat":{"id": 数字}，这个数字就是你的 Chat ID
"""

# ==================== 代码区域 (无需修改) ====================

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(message)s",
    datefmt="%Y-%m-%d %H:%M:%S"
)

USER_AGENT = (
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
    "AppleWebKit/537.36 (KHTML, like Gecko) "
    "Chrome/131.0.0.0 Safari/537.36"
)


def send_telegram(message: str) -> bool:
    """发送 Telegram 消息"""
    if not TG_BOT_TOKEN or not TG_CHAT_ID:
        logging.warning("未配置 Telegram，跳过通知")
        return False
    
    url = f"https://api.telegram.org/bot{TG_BOT_TOKEN}/sendMessage"
    data = json.dumps({
        "chat_id": TG_CHAT_ID,
        "text": message,
        "parse_mode": "HTML"
    }).encode("utf-8")
    
    req = urllib.request.Request(
        url,
        data=data,
        headers={"Content-Type": "application/json"},
        method="POST"
    )
    
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            return resp.status == 200
    except Exception as e:
        logging.error(f"Telegram 发送失败: {e}")
        return False


def sign_in(cookie: str) -> Tuple[bool, str]:
    """
    执行签到
    返回: (是否成功, 结果消息)
    """
    url = f"{BASE_URL}/api/user/sign_in"
    
    req = urllib.request.Request(
        url,
        data=b"",
        headers={
            "User-Agent": USER_AGENT,
            "Cookie": f"session={cookie}",
            "Content-Type": "application/json",
        },
        method="POST"
    )
    
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            status_code = resp.status
            body = resp.read().decode("utf-8")
    except urllib.error.HTTPError as e:
        if e.code == 401:
            return False, "❌ Cookie 无效(401)"
        return False, f"❌ HTTP {e.code}: {e.reason}"
    except Exception as e:
        return False, f"❌ 请求异常: {e}"
    
    if status_code != 200:
        return False, f"❌ HTTP {status_code}: {body}"
    
    try:
        data = json.loads(body)
    except json.JSONDecodeError:
        return False, f"❌ 响应非JSON: {body}"
    
    if not isinstance(data, dict):
        return True, f"✅ 返回: {data}"
    
    success = data.get("success")
    message = data.get("message", "")
    
    if success is True:
        if message.strip():
            return True, f"✅ {message.strip()}"
        return True, "✅ 今日已签到"
    
    if success is False:
        if message.strip():
            return False, f"❌ {message.strip()}"
        return False, f"❌ 签到失败: {data}"
    
    return True, f"✅ 返回: {data}"


def main():
    # 过滤掉空 Cookie
    valid_cookies = [c.strip() for c in COOKIES if c.strip()]
    
    if not valid_cookies:
        logging.error("❌ 请先在脚本中配置 COOKIES 列表!")
        logging.error("   获取方式见脚本开头的说明")
        return
    
    logging.info("=" * 50)
    logging.info("AnyRouter 签到开始")
    logging.info(f"共 {len(valid_cookies)} 个账号")
    logging.info("=" * 50)
    
    results: List[str] = []
    results.append("🔔 <b>AnyRouter 签到结果</b>\n")
    
    success_count = 0
    fail_count = 0
    
    for idx, cookie in enumerate(valid_cookies, start=1):
        logging.info(f"正在签到账号 #{idx}...")
        ok, msg = sign_in(cookie)
        
        result_line = f"账号 #{idx}: {msg}"
        results.append(result_line)
        logging.info(result_line)
        
        if ok:
            success_count += 1
        else:
            fail_count += 1
    
    # 汇总
    summary = f"\n📊 <b>汇总</b>: 成功 {success_count} / 失败 {fail_count} / 共 {len(valid_cookies)}"
    results.append(summary)
    logging.info(summary)
    
    # 发送 Telegram 通知
    full_message = "\n".join(results)
    if send_telegram(full_message):
        logging.info("✅ Telegram 通知已发送")
    else:
        logging.warning("⚠️ Telegram 通知未发送 (未配置或发送失败)")
    
    logging.info("签到任务完成")


if __name__ == "__main__":
    main()
