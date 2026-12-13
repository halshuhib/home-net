#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
بوابة «شبكتي المنزلية» المحلية — نسخة أولى مجانية دون أي مكتبات خارجية.

تعمل على كمبيوتر المستخدم المشبوك بشبكة المودم (واي فاي أو كيبل):
  1. تكتشف عنوان المودم تلقائياً (بوابة الشبكة الافتراضية ثم عناوين شائعة).
  2. عند أول اتصال تطلب تصريحاً صريحاً من صاحب المودم بالتحكم ونطاقه
     (اكتشاف، أجهزة، ضيوف، حظر، حدود) يُسجل بتاريخه في المنصة دون أي
     بيانات دخول، ثم تطلب اسم مستخدم المودم وكلمة مروره محلياً على هذا
     الجهاز فقط وتحفظهما مشفرين محلياً على جهاز البوابة بمفتاح جهاز
     المستخدم لسهولة التحكم مستقبلاً — لا تُرسلان للسحابة ولا تظهران في
     المنصة ولا تُحفظان نصاً صريحاً أبداً. إلغاء التصريح من المنصة أو
     البوابة يحذف المحفوظ ويوقف التحكم.
  3. تتعرف على الشركة والطراز والأجهزة والاستهلاك قدر ما تتيحه واجهة
     المودم (دعم واجهات هواوي/بروفي HiLink الشائعة)، وترسل للمنصة
     بيانات تقنية فقط، وتنفّذ الأوامر المعلّقة وتبلّغ بنتيجتها بصدق:
     ما لا تستطيع تنفيذه تعلّمه «فشل» مع السبب، لا «نُفّذ».

حدود صريحة: هذه النسخة الأولى لم تُختبر على مودم حقيقي بعد؛ واجهات
المودمات تختلف بين الطرازات وإصدارات البرمجية، فقد يعمل الاكتشاف
والمزامنة دون تنفيذ بعض الأوامر (كشبكة الضيوف) على طرازك.
"""
import base64
import getpass
import hashlib
import json
import os
import platform
import re
import secrets
import socket
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
from datetime import datetime, timezone

# إعدادات Firebase العامة للمنصة (نفسها المنشورة في صفحة الويب؛ ليست سراً،
# والوصول للبيانات تحكمه قواعد Firestore وحساب المستخدم نفسه).
FIREBASE_API_KEY = "AIzaSyA5T7lorcy83xGdaLtYhKQN4qA4SoYLZB4"
FIREBASE_PROJECT_ID = "home-net-a9797"
PLATFORM_URL = "https://halshuhib.github.io/home-net/"

COMMON_MODEM_IPS = ["192.168.1.1", "192.168.0.1", "192.168.8.1", "10.0.0.1"]
CONFIG_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "gateway_config.json")
CREDENTIALS_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                "gateway_credentials.enc.json")
DEVICE_KEY_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                               "gateway_device.key")
CONSENT_SCOPES = [
    ("discover", "اكتشاف المودم وبياناته التقنية"),
    ("devices", "قراءة الأجهزة المتصلة والاستهلاك"),
    ("guest", "تشغيل شبكة الضيوف وإيقافها وتغيير كلمتها"),
    ("block", "حظر أجهزة وإلغاء حظرها"),
    ("limits", "تطبيق حدود الأعضاء والأبناء"),
]
POLL_SECONDS = 30


# ---------------------------------------------------------------- أدوات عامة
def log(msg):
    print("[%s] %s" % (datetime.now().strftime("%H:%M:%S"), msg), flush=True)


def http_request(url, data=None, headers=None, timeout=8, method=None):
    """طلب HTTP بسيط يعيد (status, text, headers) دون رمي استثناء لرموز HTTP."""
    req = urllib.request.Request(url, data=data, method=method or ("POST" if data else "GET"))
    for k, v in (headers or {}).items():
        req.add_header(k, v)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return resp.status, resp.read().decode("utf-8", "replace"), dict(resp.headers)
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode("utf-8", "replace"), dict(e.headers or {})


def xml_text(xml_str, tag):
    """استخراج نص وسم من رد XML للمودم (بحث بسيط متحمل لاختلاف البنية)."""
    if not xml_str:
        return ""
    try:
        root = ET.fromstring(xml_str)
        for el in root.iter():
            if el.tag.split("}")[-1] == tag and el.text:
                return el.text.strip()
    except ET.ParseError:
        m = re.search(r"<%s>(.*?)</%s>" % (re.escape(tag), re.escape(tag)), xml_str, re.S)
        if m:
            return m.group(1).strip()
    return ""


# ------------------------------------------------------- اكتشاف عنوان المودم
def parse_linux_default_gateway(route_text):
    """من محتوى /proc/net/route: البوابة الافتراضية بصيغة hex معكوسة البايتات."""
    for line in (route_text or "").splitlines()[1:]:
        parts = line.split()
        if len(parts) >= 3 and parts[1] == "00000000" and parts[2] != "00000000":
            try:
                raw = bytes.fromhex(parts[2])
                return ".".join(str(b) for b in reversed(raw))
            except ValueError:
                return None
    return None


def parse_windows_default_gateway(ipconfig_text):
    m = re.search(r"Default Gateway[ .]*:\s*(\d+\.\d+\.\d+\.\d+)", ipconfig_text or "")
    return m.group(1) if m else None


def parse_macos_default_gateway(route_text):
    m = re.search(r"gateway:\s*(\d+\.\d+\.\d+\.\d+)", route_text or "")
    return m.group(1) if m else None


def detect_default_gateway():
    system = platform.system()
    try:
        if system == "Linux":
            with open("/proc/net/route", encoding="utf-8", errors="replace") as f:
                return parse_linux_default_gateway(f.read())
        if system == "Windows":
            out = subprocess.run(["ipconfig"], capture_output=True, text=True, timeout=10).stdout
            return parse_windows_default_gateway(out)
        if system == "Darwin":
            out = subprocess.run(["route", "-n", "get", "default"],
                                 capture_output=True, text=True, timeout=10).stdout
            return parse_macos_default_gateway(out)
    except Exception:
        return None
    return None


def modem_candidates(saved_ip=None):
    """عناوين المودم المرشحة بالترتيب: المحفوظ، بوابة الشبكة الفعلية، الشائعة."""
    ordered = []
    for ip in [saved_ip, detect_default_gateway()] + COMMON_MODEM_IPS:
        if ip and ip not in ordered:
            ordered.append(ip)
    return ordered


def probe_modem(ip, timeout=2.5):
    """هل يستجيب عنوان على منفذ 80؟ يعيد نص الصفحة الأولى أو None."""
    try:
        status, text, _ = http_request("http://%s/" % ip, timeout=timeout)
        if status and text:
            return text
    except Exception:
        return None
    return None


def identify_brand(page_text, device_name=""):
    hay = (page_text or "") + " " + (device_name or "")
    if re.search(r"brovi", hay, re.I):
        return "Brovi"
    if re.search(r"huawei|hilink", hay, re.I):
        return "Huawei"
    if re.search(r"zte", hay, re.I):
        return "ZTE"
    if re.search(r"tp-?link", hay, re.I):
        return "TP-Link"
    if re.search(r"netgear", hay, re.I):
        return "NETGEAR"
    if re.search(r"d-?link", hay, re.I):
        return "D-Link"
    if re.search(r"nokia", hay, re.I):
        return "Nokia"
    return ""


# ------------------------------------------- واجهة هواوي/بروفي HiLink الشائعة
def hilink_password_encode(username, password, token):
    """ترميز دخول HiLink الشائع (password_type=4)."""
    inner = base64.b64encode(hashlib.sha256(password.encode()).digest()).decode()
    outer = hashlib.sha256((username + inner + token).encode()).digest()
    return base64.b64encode(outer).decode()


class HiLinkModem:
    """عميل واجهة HiLink (هواوي/بروفي CPE) — أفضل جهد، يختلف بين الطرازات."""

    def __init__(self, ip):
        self.base = "http://%s" % ip
        self.ip = ip
        self.cookie = ""
        self.token = ""

    def _headers(self, extra=None):
        h = {"Content-Type": "application/x-www-form-urlencoded; charset=UTF-8",
             "X-Requested-With": "XMLHttpRequest"}
        if self.cookie:
            h["Cookie"] = self.cookie
        if self.token:
            h["__RequestVerificationToken"] = self.token
        h.update(extra or {})
        return h

    def _get(self, path):
        status, text, headers = http_request(self.base + path, headers=self._headers())
        self._absorb(headers, text)
        return status, text

    def _post_xml(self, path, xml_body):
        status, text, headers = http_request(
            self.base + path, data=xml_body.encode(),
            headers=self._headers({"Content-Type": "text/xml"}))
        self._absorb(headers, text)
        return status, text

    def _absorb(self, headers, text):
        cookie = headers.get("Set-Cookie") or headers.get("set-cookie") or ""
        if cookie:
            self.cookie = cookie.split(";")[0]
        token = xml_text(text, "TokInfo") or headers.get("__RequestVerificationToken") or ""
        if token:
            self.token = token

    def login(self, username, password):
        """دخول محلي للمودم. يعيد (ok, رسالة). كلمة المرور لا تغادر الجهاز."""
        try:
            self._get("/api/webserver/SesTokInfo")
            if not self.token:
                self._get("/api/webserver/token")
            encoded = hilink_password_encode(username, password, self.token)
            body = ("<?xml version=\"1.0\" encoding=\"UTF-8\"?><request>"
                    "<Username>%s</Username><Password>%s</Password>"
                    "<password_type>4</password_type></request>"
                    % (username, encoded))
            _, text = self._post_xml("/api/user/login", body)
            if "<response>OK</response>" in text or xml_text(text, "response") == "OK":
                return True, "تم الدخول إلى المودم محلياً"
            code = xml_text(text, "code")
            # بعض الطرازات تقبل كلمة المرور نصاً مع النوع 0
            body0 = ("<?xml version=\"1.0\" encoding=\"UTF-8\"?><request>"
                     "<Username>%s</Username><Password>%s</Password>"
                     "<password_type>0</password_type></request>" % (username, password))
            self._get("/api/webserver/SesTokInfo")
            _, text0 = self._post_xml("/api/user/login", body0)
            if xml_text(text0, "response") == "OK":
                return True, "تم الدخول إلى المودم محلياً"
            return False, "رفض المودم الدخول (رمز %s) — تحقق من اسم المستخدم وكلمة مرور المودم" % (code or "?")
        except Exception as e:
            return False, "تعذر الاتصال بواجهة المودم: %s" % e

    def device_information(self):
        try:
            _, text = self._get("/api/device/information")
            name = xml_text(text, "DeviceName")
            if not name:
                return None
            return {
                "brand": identify_brand("", name) or "Huawei",
                "model": name,
                "firmware": xml_text(text, "SoftwareVersion"),
                "mac": xml_text(text, "MacAddress1") or xml_text(text, "MacAddress"),
                "interfaces": ["Wi-Fi", "LAN"],
            }
        except Exception:
            return None

    def host_list(self):
        """الأجهزة المتصلة من واجهة HiLink إن أتاحتها."""
        devices = []
        for path in ("/api/wlan/host-list", "/api/monitoring/status"):
            try:
                _, text = self._get(path)
                devices = parse_host_list(text)
                if devices:
                    return devices
            except Exception:
                continue
        return devices

    def traffic_bytes(self):
        """إجمالي بايتات التنزيل+الرفع التراكمي إن أتاحته الواجهة."""
        try:
            _, text = self._get("/api/monitoring/traffic-statistics")
            down = xml_text(text, "TotalDownload")
            up = xml_text(text, "TotalUpload")
            if down.isdigit() or up.isdigit():
                return int(down or 0) + int(up or 0)
        except Exception:
            pass
        return None

    def guest_wifi(self, enable, ssid="", password=""):
        """محاولة تشغيل/إيقاف شبكة ضيوف HiLink — تجريبية وتختلف بين الطرازات."""
        body = ("<?xml version=\"1.0\" encoding=\"UTF-8\"?><request>"
                "<GuestWifiEnable>%d</GuestWifiEnable>"
                "<GuestWifiSsid>%s</GuestWifiSsid>"
                "<GuestWifiPassword>%s</GuestWifiPassword></request>"
                % (1 if enable else 0, ssid, password))
        for path in ("/api/wlan/guest-wifi-settings", "/api/wlan/guest-network-settings"):
            try:
                self._get("/api/webserver/SesTokInfo")
                _, text = self._post_xml(path, body)
                if xml_text(text, "response") == "OK":
                    return True, "نفّذ المودم أمر شبكة الضيوف عبر %s" % path
            except Exception:
                continue
        return False, "لم تقبل واجهة هذا المودم أمر شبكة الضيوف (تجريبي وغير مختبر على طرازك)؛ فعّلها يدوياً من صفحة المودم بنفس الاسم وكلمة المرور"


def parse_host_list(xml_str):
    """تحليل قائمة أجهزة HiLink إلى [{name, mac, ip}]."""
    devices = []
    if not xml_str:
        return devices
    try:
        root = ET.fromstring(xml_str)
    except ET.ParseError:
        return devices
    for host in root.iter():
        if host.tag.split("}")[-1].lower() not in ("host", "device"):
            continue
        fields = {}
        for child in host:
            fields[child.tag.split("}")[-1]] = (child.text or "").strip()
        mac = fields.get("MacAddress") or fields.get("MACAddress") or fields.get("mac") or ""
        if not mac:
            continue
        devices.append({
            "name": fields.get("HostName") or fields.get("DeviceName") or fields.get("name") or "جهاز متصل",
            "mac": mac.upper(),
            "ip": fields.get("IpAddress") or fields.get("IPAddress") or fields.get("ip") or "",
        })
    return devices


# --------------------------------- تشفير بيانات دخول المودم محلياً فقط
# ChaCha20 + HMAC-SHA256 (تشفير ثم توقيع) بمفتاح جهاز عشوائي يُولد على
# جهاز المستخدم ويُحفظ بصلاحيات مقيدة بجانب البوابة. لا تغادر بيانات
# الدخول هذا الجهاز إطلاقاً: لا سحابة، لا منصة، لا نص صريح أبداً.
def _rotl32(v, n):
    return ((v << n) | (v >> (32 - n))) & 0xFFFFFFFF


def _quarter_round(x, a, b, c, d):
    x[a] = (x[a] + x[b]) & 0xFFFFFFFF; x[d] ^= x[a]; x[d] = _rotl32(x[d], 16)
    x[c] = (x[c] + x[d]) & 0xFFFFFFFF; x[b] ^= x[c]; x[b] = _rotl32(x[b], 12)
    x[a] = (x[a] + x[b]) & 0xFFFFFFFF; x[d] ^= x[a]; x[d] = _rotl32(x[d], 8)
    x[c] = (x[c] + x[d]) & 0xFFFFFFFF; x[b] ^= x[c]; x[b] = _rotl32(x[b], 7)


def chacha20_xor(key, nonce, data, counter=1):
    """ChaCha20 (RFC 8439): مفتاح 32 بايت وnonce ‏12 بايت."""
    consts = [0x61707865, 0x3320646E, 0x79622D32, 0x6B206574]
    key_words = [int.from_bytes(key[i:i + 4], "little") for i in range(0, 32, 4)]
    nonce_words = [int.from_bytes(nonce[i:i + 4], "little") for i in range(0, 12, 4)]
    out = bytearray()
    for block_start in range(0, len(data), 64):
        state = consts + key_words + [counter] + nonce_words
        working = state[:]
        for _ in range(10):
            _quarter_round(working, 0, 4, 8, 12)
            _quarter_round(working, 1, 5, 9, 13)
            _quarter_round(working, 2, 6, 10, 14)
            _quarter_round(working, 3, 7, 11, 15)
            _quarter_round(working, 0, 5, 10, 15)
            _quarter_round(working, 1, 6, 11, 12)
            _quarter_round(working, 2, 7, 8, 13)
            _quarter_round(working, 3, 4, 9, 14)
        keystream = b"".join(
            ((working[i] + state[i]) & 0xFFFFFFFF).to_bytes(4, "little")
            for i in range(16))
        chunk = data[block_start:block_start + 64]
        out.extend(b ^ k for b, k in zip(chunk, keystream))
        counter += 1
    return bytes(out)


def _device_key(create=True):
    if os.path.exists(DEVICE_KEY_PATH):
        with open(DEVICE_KEY_PATH, "rb") as f:
            key = f.read()
        return key if len(key) == 32 else None
    if not create:
        return None
    key = secrets.token_bytes(32)
    fd = os.open(DEVICE_KEY_PATH, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "wb") as f:
        f.write(key)
    return key


def store_modem_credentials(username, password, consent):
    """حفظ مشفر محلياً فقط؛ يعيد True عند النجاح."""
    key = _device_key(create=True)
    nonce = secrets.token_bytes(12)
    plain = json.dumps({"username": username, "password": password},
                       ensure_ascii=False).encode()
    cipher = chacha20_xor(key, nonce, plain)
    mac = __import__("hmac").new(key, nonce + cipher, hashlib.sha256).hexdigest()
    record = {"version": 1, "nonce": base64.b64encode(nonce).decode(),
              "ciphertext": base64.b64encode(cipher).decode(), "mac": mac,
              "consent": consent}
    fd = os.open(CREDENTIALS_PATH, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(record, f, ensure_ascii=False, indent=2)
    return True


def load_modem_credentials():
    """فك المحفوظ محلياً؛ يعيد (username, password, consent) أو None."""
    try:
        with open(CREDENTIALS_PATH, encoding="utf-8") as f:
            record = json.load(f)
        key = _device_key(create=False)
        if not key:
            return None
        nonce = base64.b64decode(record["nonce"])
        cipher = base64.b64decode(record["ciphertext"])
        mac = __import__("hmac").new(key, nonce + cipher, hashlib.sha256).hexdigest()
        if not __import__("hmac").compare_digest(mac, record.get("mac", "")):
            log("تنبيه: ملف بيانات دخول المودم المشفر تالف أو عُبث به؛ سأطلبها مجدداً.")
            return None
        data = json.loads(chacha20_xor(key, nonce, cipher).decode())
        return data["username"], data["password"], record.get("consent") or {}
    except Exception:
        return None


def delete_modem_credentials():
    """حذف المحفوظ ومفتاح الجهاز عند إلغاء التصريح — يتوقف التحكم."""
    removed = False
    for path in (CREDENTIALS_PATH, DEVICE_KEY_PATH):
        try:
            os.remove(path)
            removed = True
        except FileNotFoundError:
            pass
    return removed


def ask_modem_consent():
    """تصريح صريح من صاحب المودم؛ يعيد dict التصريح أو None عند الرفض."""
    print("\n--- تصريح صاحب المودم بالتحكم ---")
    print("أنت صاحب هذا المودم، وبموافقتك تتصل البوابة المحلية به على جهازك")
    print("المشبوك بالشبكة وتتحكم به ضمن النطاق الذي تختاره فقط:")
    for i, (_, label) in enumerate(CONSENT_SCOPES, 1):
        print("  %d) %s" % (i, label))
    print("بيانات دخول المودم تُحفظ مشفرة محلياً على هذا الجهاز فقط بمفتاح")
    print("جهازك، ولا تُرسل للسحابة ولا تظهر في المنصة ولا تُحفظ نصاً صريحاً.")
    print("يمكنك إلغاء التصريح في أي وقت من المنصة (المنازل والبوابة) أو")
    print("بحذف ملفات البوابة؛ عندها تُحذف بيانات الدخول ويتوقف التحكم.")
    answer = input("هل تصرّح للنظام بالتحكم بمودمك ضمن هذا النطاق؟ اكتب «أوافق»: ").strip()
    if answer not in ("أوافق", "اوافق", "yes", "y"):
        return None
    chosen = input("أرقام النطاق مفصولة بفواصل (فارغ = الكل): ").strip()
    if chosen:
        scope = []
        for part in re.split(r"[,،\s]+", chosen):
            if part.isdigit() and 1 <= int(part) <= len(CONSENT_SCOPES):
                scope.append(CONSENT_SCOPES[int(part) - 1][0])
        if not scope:
            scope = [s for s, _ in CONSENT_SCOPES]
    else:
        scope = [s for s, _ in CONSENT_SCOPES]
    return {"granted": True, "grantedAt": now_iso(), "scope": scope}



# ------------------------------------------------------------- منصة Firestore
def fs_encode(value):
    if value is None:
        return {"nullValue": None}
    if isinstance(value, bool):
        return {"booleanValue": value}
    if isinstance(value, int):
        return {"integerValue": str(value)}
    if isinstance(value, float):
        return {"doubleValue": value}
    if isinstance(value, str):
        return {"stringValue": value}
    if isinstance(value, list):
        return {"arrayValue": {"values": [fs_encode(v) for v in value]}}
    if isinstance(value, dict):
        return {"mapValue": {"fields": {k: fs_encode(v) for k, v in value.items()}}}
    return {"stringValue": str(value)}


def fs_decode(field):
    if not isinstance(field, dict):
        return None
    if "stringValue" in field:
        return field["stringValue"]
    if "integerValue" in field:
        return int(field["integerValue"])
    if "doubleValue" in field:
        return float(field["doubleValue"])
    if "booleanValue" in field:
        return bool(field["booleanValue"])
    if "nullValue" in field:
        return None
    if "arrayValue" in field:
        return [fs_decode(v) for v in field["arrayValue"].get("values", [])]
    if "mapValue" in field:
        return {k: fs_decode(v) for k, v in field["mapValue"].get("fields", {}).items()}
    if "timestampValue" in field:
        return field["timestampValue"]
    return None


def fs_doc_to_dict(doc):
    out = {"_id": (doc.get("name") or "").rsplit("/", 1)[-1]}
    for k, v in (doc.get("fields") or {}).items():
        out[k] = fs_decode(v)
    return out


class Platform:
    """اتصال المنصة بحساب المشترك نفسه؛ كلمة مرور حسابه محلياً فقط أيضاً."""

    def __init__(self):
        self.id_token = ""
        self.refresh_token = ""
        self.uid = ""
        self.token_expires = 0

    def sign_in(self, email, password):
        url = ("https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key="
               + FIREBASE_API_KEY)
        status, text, _ = http_request(
            url, data=json.dumps({"email": email, "password": password,
                                  "returnSecureToken": True}).encode(),
            headers={"Content-Type": "application/json"})
        data = json.loads(text or "{}")
        if status != 200 or "idToken" not in data:
            msg = (data.get("error") or {}).get("message", "خطأ غير معروف")
            return False, "فشل دخول المنصة: %s" % msg
        self.id_token = data["idToken"]
        self.refresh_token = data.get("refreshToken", "")
        self.uid = data.get("localId", "")
        self.token_expires = time.time() + int(data.get("expiresIn", 3600)) - 120
        return True, "تم الدخول إلى المنصة"

    def _ensure_token(self):
        if time.time() < self.token_expires or not self.refresh_token:
            return
        url = "https://securetoken.googleapis.com/v1/token?key=" + FIREBASE_API_KEY
        body = urllib.parse.urlencode(
            {"grant_type": "refresh_token", "refresh_token": self.refresh_token}).encode()
        status, text, _ = http_request(
            url, data=body, headers={"Content-Type": "application/x-www-form-urlencoded"})
        data = json.loads(text or "{}")
        if status == 200 and "id_token" in data:
            self.id_token = data["id_token"]
            self.refresh_token = data.get("refresh_token", self.refresh_token)
            self.token_expires = time.time() + int(data.get("expires_in", 3600)) - 120

    def _fs_url(self, path, query=""):
        return ("https://firestore.googleapis.com/v1/projects/%s/databases/(default)/documents/%s%s"
                % (FIREBASE_PROJECT_ID, path, query))

    def list_docs(self, collection_path):
        self._ensure_token()
        status, text, _ = http_request(
            self._fs_url(collection_path, "?pageSize=200"),
            headers={"Authorization": "Bearer " + self.id_token})
        if status != 200:
            raise RuntimeError("قراءة %s فشلت (%s)" % (collection_path, status))
        return [fs_doc_to_dict(d) for d in json.loads(text or "{}").get("documents", [])]

    def get_doc(self, doc_path):
        self._ensure_token()
        status, text, _ = http_request(
            self._fs_url(doc_path), headers={"Authorization": "Bearer " + self.id_token})
        if status == 404:
            return None
        if status != 200:
            raise RuntimeError("قراءة %s فشلت (%s)" % (doc_path, status))
        return fs_doc_to_dict(json.loads(text or "{}"))

    def patch_doc(self, doc_path, fields):
        """تحديث حقول محددة فقط (updateMask) دون مسح بقية المستند."""
        self._ensure_token()
        mask = "&".join("updateMask.fieldPaths=" + urllib.parse.quote(k) for k in fields)
        body = {"fields": {k: fs_encode(v) for k, v in fields.items()}}
        status, text, _ = http_request(
            self._fs_url(doc_path, "?" + mask), data=json.dumps(body).encode(),
            headers={"Authorization": "Bearer " + self.id_token,
                     "Content-Type": "application/json"}, method="PATCH")
        if status != 200:
            raise RuntimeError("كتابة %s فشلت (%s): %s" % (doc_path, status, text[:200]))
        return True


# ------------------------------------------------------------------ الإعدادات
def load_config():
    try:
        with open(CONFIG_PATH, encoding="utf-8") as f:
            return json.load(f)
    except Exception:
        return {}


def save_config(cfg):
    # لا تُحفظ أي كلمة مرور هنا إطلاقاً — إعدادات غير سرية فقط.
    safe = {k: v for k, v in cfg.items() if "password" not in k.lower()}
    with open(CONFIG_PATH, "w", encoding="utf-8") as f:
        json.dump(safe, f, ensure_ascii=False, indent=2)


def ask(prompt, saved=""):
    suffix = " [%s]" % saved if saved else ""
    value = input(prompt + suffix + ": ").strip()
    return value or saved


def now_iso():
    return datetime.now(timezone.utc).isoformat().replace("+00:00", "Z")


def mac_doc_id(mac):
    return "dev_" + re.sub(r"[^A-Za-z0-9]", "", mac or "").lower()


# --------------------------------------------------------------------- التشغيل
class Gateway:
    def __init__(self, cfg):
        self.cfg = cfg
        self.platform = Platform()
        self.modem = None
        self.modem_info = {}
        self.tenant_id = ""
        self.home = None
        self.consent = {"granted": False, "scope": []}

    def has_scope(self, scope):
        return bool(self.consent.get("granted")) and scope in (self.consent.get("scope") or [])

    def sync_consent(self):
        """تسجيل التصريح بتاريخه ونطاقه في المنصة — دون أي بيانات دخول."""
        self.platform.patch_doc(
            "tenants/%s/homes/%s" % (self.tenant_id, self.home["_id"]),
            {"modemConsent": {"granted": True,
                              "grantedAt": self.consent.get("grantedAt") or now_iso(),
                              "scope": self.consent.get("scope") or []}})

    def check_revocation(self):
        """إن أُلغي التصريح من المنصة: احذف المحفوظ محلياً وأوقف التحكم."""
        home = self.platform.get_doc(
            "tenants/%s/homes/%s" % (self.tenant_id, self.home["_id"]))
        consent = (home or {}).get("modemConsent") or {}
        if consent.get("granted") is False and consent.get("revokedAt"):
            granted_at = self.consent.get("grantedAt") or ""
            if consent["revokedAt"] >= granted_at:
                delete_modem_credentials()
                log("أُلغي تصريح التحكم من المنصة؛ حُذفت بيانات دخول المودم "
                    "المشفرة من هذا الجهاز وتوقف التحكم. صرّح مجدداً بتشغيل البوابة إن رغبت.")
                raise SystemExit(0)

    def connect_modem(self, modem_user, modem_password):
        for ip in modem_candidates(self.cfg.get("modemIp")):
            page = probe_modem(ip)
            if page is None:
                continue
            log("وجدت جهازاً يستجيب على %s — أحاول التعرف عليه…" % ip)
            modem = HiLinkModem(ip)
            ok, msg = modem.login(modem_user, modem_password)
            info = modem.device_information() if ok else None
            brand = (info or {}).get("brand") or identify_brand(page)
            self.modem = modem
            self.modem_info = info or {"brand": brand, "model": "", "firmware": "",
                                       "interfaces": ["Wi-Fi", "LAN"]}
            self.modem_info["gatewayIp"] = ip
            self.cfg["modemIp"] = ip
            if ok:
                log(msg + " (%s %s)" % (self.modem_info.get("brand"), self.modem_info.get("model")))
            else:
                log("تنبيه: " + msg + " — سأزامن ما أمكن دون دخول المودم.")
            return True
        log("لم يستجب أي عنوان مودم شائع. تأكد أن هذا الكمبيوتر مشبوك بشبكة المودم واي فاي أو كيبل.")
        return False

    def find_home(self):
        self.tenant_id = self.cfg.get("tenantId") or self.platform.uid
        homes = self.platform.list_docs("tenants/%s/homes" % self.tenant_id)
        token = self.cfg.get("homeToken") or ""
        for h in homes:
            if token and h.get("gatewayToken") == token and not h.get("archived"):
                self.home = h
                return h
        routers = [h for h in homes if not h.get("archived")
                   and h.get("sourceType") != "phone_hotspot"]
        if len(routers) == 1:
            self.home = routers[0]
            return self.home
        if routers:
            log("وجدت %d منازل مودم؛ أدخل رمز ربط المنزل الصحيح من لوحة المنصة." % len(routers))
        else:
            log("لم أجد منزل مودم في حسابك؛ أضف منزلاً من المنصة أولاً: " + PLATFORM_URL)
        return None

    def sync_home(self):
        fields = {
            "gatewayStatus": "online",
            "gatewayLastSeen": now_iso(),
            "discoveryStatus": "done",
            "discoveredRouter": {
                "brand": self.modem_info.get("brand", ""),
                "model": self.modem_info.get("model", ""),
                "firmware": self.modem_info.get("firmware", ""),
                "interfaces": self.modem_info.get("interfaces", []),
                "gatewayIp": self.modem_info.get("gatewayIp", ""),
                "discoveredAt": now_iso(),
            },
        }
        if self.modem_info.get("model"):
            fields["routerModel"] = self.modem_info["model"]
        self.platform.patch_doc(
            "tenants/%s/homes/%s" % (self.tenant_id, self.home["_id"]), fields)

    def sync_devices(self):
        if not self.modem or not self.has_scope("devices"):
            return 0
        count = 0
        for dev in self.modem.host_list():
            doc_id = mac_doc_id(dev["mac"])
            path = "tenants/%s/devices/%s" % (self.tenant_id, doc_id)
            existing = self.platform.get_doc(path)
            fields = {"mac": dev["mac"], "homeId": self.home["_id"],
                      "lastSeen": now_iso(), "ip": dev.get("ip", "")}
            if existing is None:
                fields.update({"name": dev["name"], "memberId": "",
                               "blocked": False, "archived": False})
            # جهاز قائم: لا نمس اسمه ولا مالكه ولا حظره ولا أرشفته.
            self.platform.patch_doc(path, fields)
            count += 1
        return count

    def sync_usage(self):
        if not self.modem or not self.has_scope("devices"):
            return
        total = self.modem.traffic_bytes()
        if total is None:
            return
        today = datetime.now().strftime("%Y-%m-%d")
        last_total = self.cfg.get("lastTrafficBytes")
        last_date = self.cfg.get("lastTrafficDate")
        today_gb = float(self.cfg.get("todayUsageGB") or 0)
        if last_date != today:
            today_gb = 0.0
        if isinstance(last_total, (int, float)) and total >= last_total:
            today_gb += (total - last_total) / (1024 ** 3)
        self.cfg.update({"lastTrafficBytes": total, "lastTrafficDate": today,
                         "todayUsageGB": round(today_gb, 4)})
        save_config(self.cfg)
        self.platform.patch_doc(
            "tenants/%s/usage/use_gw_%s" % (self.tenant_id, today.replace("-", "")),
            {"kind": "gateway", "homeId": self.home["_id"], "memberId": "",
             "deviceId": "", "date": today, "gb": round(today_gb, 3),
             "minutes": 0, "archived": False})

    def execute_command(self, cmd):
        """تنفيذ أمر معلّق بصدق: (done, ملاحظة)."""
        ctype = cmd.get("type")
        payload = cmd.get("payload") or {}
        if ctype == "revoke_consent":
            delete_modem_credentials()
            self.consent = {"granted": False, "scope": []}
            return True, "حُذفت بيانات دخول المودم المشفرة من جهاز البوابة وتوقف التحكم"
        if ctype == "discover_router":
            if not self.has_scope("discover"):
                return False, "لا تصريح سارٍ بنطاق الاكتشاف"
            self.sync_home()
            n = self.sync_devices()
            return True, "اكتشفت البوابة المودم (%s %s) و%d جهازاً متصلاً" % (
                self.modem_info.get("brand"), self.modem_info.get("model"), n)
        if ctype in ("guest_on", "guest_password", "guest_off") and not self.has_scope("guest"):
            return False, "لا تصريح سارٍ بنطاق شبكة الضيوف"
        if ctype in ("guest_on", "guest_password"):
            if not self.modem:
                return False, "البوابة غير متصلة بالمودم"
            return self.modem.guest_wifi(True, payload.get("ssid", ""),
                                         payload.get("password", ""))
        if ctype == "guest_off":
            if not self.modem:
                return False, "البوابة غير متصلة بالمودم"
            return self.modem.guest_wifi(False)
        if ctype in ("block_device", "unblock_device") and not self.has_scope("block"):
            return False, "لا تصريح سارٍ بنطاق حظر الأجهزة"
        if ctype in ("pause_member", "resume_member", "apply_member_limits") \
                and not self.has_scope("limits"):
            return False, "لا تصريح سارٍ بنطاق حدود الأعضاء"
        return False, ("أمر «%s» غير مدعوم في نسخة البوابة الأولى لهذا المودم بعد؛ "
                       "نفّذه يدوياً من صفحة المودم" % ctype)

    def poll_commands(self):
        self.check_revocation()
        commands = self.platform.list_docs("tenants/%s/commands" % self.tenant_id)
        pending = [c for c in commands if c.get("status") == "pending"
                   and not c.get("archived") and c.get("homeId") == self.home["_id"]]
        for cmd in pending:
            log("أمر معلّق: %s" % (cmd.get("label") or cmd.get("type")))
            try:
                done, note = self.execute_command(cmd)
            except Exception as e:
                done, note = False, "خطأ أثناء التنفيذ: %s" % e
            try:
                self.platform.patch_doc(
                    "tenants/%s/commands/%s" % (self.tenant_id, cmd["_id"]),
                    {"status": "done" if done else "failed",
                     "executedAt": now_iso(), "resultNote": note})
                log(("نُفّذ: " if done else "فشل: ") + note)
            except Exception as e:
                log("تعذر تعليم نتيجة الأمر في المنصة (%s). إن كنت مشتركاً لا مالكاً "
                    "فيلزم نشر قواعد Firestore المحدثة من مالك المنصة." % e)

    def run_forever(self):
        self.sync_home()
        n = self.sync_devices()
        log("زامنت المنزل و%d جهازاً. أراقب الأوامر كل %d ثانية — أبقِ النافذة مفتوحة، "
            "وللإيقاف اضغط Ctrl+C." % (n, POLL_SECONDS))
        while True:
            try:
                self.poll_commands()
                self.sync_home()
                self.sync_devices()
                self.sync_usage()
            except Exception as e:
                log("خطأ مؤقت: %s — سأعيد المحاولة." % e)
            time.sleep(POLL_SECONDS)


def main():
    print("=" * 60)
    print("بوابة شبكتي المنزلية المحلية — اتصال تلقائي بالمودم")
    print("تأكد أن هذا الكمبيوتر مشبوك بشبكة مودمك واي فاي أو كيبل.")
    print("بيانات دخول المودم تُحفظ مشفرة محلياً على هذا الجهاز فقط")
    print("بتصريحك الصريح، ولا تُرسل للسحابة ولا تظهر في المنصة أبداً.")
    print("=" * 60)
    cfg = load_config()
    cfg["platformEmail"] = ask("بريد حسابك في المنصة", cfg.get("platformEmail", ""))
    platform_password = (os.environ.get("HOME_NET_PLATFORM_PASSWORD")
                         or getpass.getpass("كلمة مرور حسابك في المنصة (لن تُحفظ): "))
    cfg["homeToken"] = ask("رمز ربط المنزل من لوحة المنصة (المنازل والبوابة)",
                           cfg.get("homeToken", ""))
    save_config(cfg)

    gw = Gateway(cfg)
    ok, msg = gw.platform.sign_in(cfg["platformEmail"], platform_password)
    platform_password = ""
    log(msg)
    if not ok:
        return 1
    if not gw.find_home():
        return 1
    log("المنزل: %s" % gw.home.get("name", ""))

    stored = load_modem_credentials()
    platform_consent = gw.home.get("modemConsent") or {}
    if stored and platform_consent.get("granted") is False \
            and platform_consent.get("revokedAt"):
        # أُلغي التصريح من المنصة بعد آخر تصريح محلي: احذف واطلب تصريحاً جديداً
        if platform_consent["revokedAt"] >= (stored[2].get("grantedAt") or ""):
            delete_modem_credentials()
            stored = None
            log("وجدت تصريحاً ملغى من المنصة؛ حُذفت بيانات دخول المودم المحفوظة محلياً.")
    if stored:
        modem_user, modem_password, gw.consent = stored
        log("وجدت تصريحاً سارياً وبيانات دخول مودم محفوظة مشفرة على هذا الجهاز؛ "
            "لن أطلب كلمة مرور المودم مجدداً.")
    else:
        consent = ask_modem_consent()
        if not consent:
            log("لم تصرّح بالتحكم؛ لن تتصل البوابة بمودمك. شغّلها مجدداً إن رغبت بالتصريح.")
            return 1
        gw.consent = consent
        modem_user = ask("اسم مستخدم المودم (غالباً admin)", cfg.get("modemUser", "admin"))
        modem_password = (os.environ.get("HOME_NET_MODEM_PASSWORD")
                          or getpass.getpass("كلمة مرور المودم (ستُحفظ مشفرة على هذا الجهاز فقط): "))
        cfg["modemUser"] = modem_user
        store_modem_credentials(modem_user, modem_password, consent)
        log("حُفظت بيانات دخول المودم مشفرة محلياً على هذا الجهاز فقط بمفتاح جهازك.")
    gw.sync_consent()
    if not gw.connect_modem(modem_user, modem_password):
        modem_password = ""
        return 1
    modem_password = ""
    save_config(cfg)
    try:
        gw.run_forever()
    except KeyboardInterrupt:
        log("أُوقفت البوابة. ستبقى الأوامر الجديدة بانتظار التنفيذ حتى تشغّلها مجدداً.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
