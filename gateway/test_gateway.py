# -*- coding: utf-8 -*-
"""اختبارات بوابة شبكتي المنزلية المحلية — دون شبكة حقيقية: python3 -m unittest"""
import hashlib
import base64
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import home_net_gateway as gw


class TestGatewayPure(unittest.TestCase):
    def test_linux_default_gateway(self):
        route = ("Iface\tDestination\tGateway\tFlags\n"
                 "wlan0\t00000000\t0101A8C0\t0003\n"
                 "wlan0\t0001A8C0\t00000000\t0001\n")
        self.assertEqual(gw.parse_linux_default_gateway(route), "192.168.1.1")

    def test_windows_and_macos_gateway(self):
        self.assertEqual(
            gw.parse_windows_default_gateway("   Default Gateway . . . : 192.168.8.1"),
            "192.168.8.1")
        self.assertEqual(
            gw.parse_macos_default_gateway("    gateway: 10.0.0.1"), "10.0.0.1")

    def test_candidates_order_and_dedup(self):
        cands = gw.modem_candidates("192.168.8.1")
        self.assertEqual(cands[0], "192.168.8.1")
        self.assertEqual(len(cands), len(set(cands)))
        for ip in gw.COMMON_MODEM_IPS:
            self.assertIn(ip, cands)

    def test_hilink_password_encode(self):
        inner = base64.b64encode(hashlib.sha256(b"secret").digest()).decode()
        expected = base64.b64encode(
            hashlib.sha256(("admin" + inner + "tok").encode()).digest()).decode()
        self.assertEqual(gw.hilink_password_encode("admin", "secret", "tok"), expected)

    def test_identify_brand(self):
        self.assertEqual(gw.identify_brand("<title>Brovi</title>"), "Brovi")
        self.assertEqual(gw.identify_brand("", "H155-381"), "")
        self.assertEqual(gw.identify_brand("HUAWEI HiLink"), "Huawei")
        self.assertEqual(gw.identify_brand("unknown"), "")

    def test_parse_host_list(self):
        xml = ("<response><Hosts>"
               "<Host><HostName>Phone</HostName><MacAddress>aa:bb:cc:dd:ee:ff</MacAddress>"
               "<IpAddress>192.168.8.10</IpAddress></Host>"
               "<Host><HostName>NoMac</HostName></Host>"
               "</Hosts></response>")
        devices = gw.parse_host_list(xml)
        self.assertEqual(len(devices), 1)
        self.assertEqual(devices[0]["mac"], "AA:BB:CC:DD:EE:FF")
        self.assertEqual(devices[0]["ip"], "192.168.8.10")
        self.assertEqual(gw.parse_host_list("not xml"), [])

    def test_firestore_encode_decode_roundtrip(self):
        value = {"name": "منزل", "n": 3, "f": 1.5, "ok": True, "none": None,
                 "list": ["a", 2], "map": {"x": "y"}}
        decoded = {k: gw.fs_decode(gw.fs_encode(v)) for k, v in value.items()}
        self.assertEqual(decoded, value)

    def test_mac_doc_id(self):
        self.assertEqual(gw.mac_doc_id("AA:BB:CC:DD:EE:FF"), "dev_aabbccddeeff")

    def test_chacha20_rfc8439_vector(self):
        key = bytes(range(32))
        nonce = bytes.fromhex("000000090000004a00000000")
        plain = (b"Ladies and Gentlemen of the class of '99: If I could offer you "
                 b"only one tip for the future, sunscreen would be it.")
        cipher = gw.chacha20_xor(key, nonce, plain, counter=1)
        # متجه كتلة RFC 8439 §2.3.2 عند تشفير أصفار
        block = gw.chacha20_xor(key, nonce, bytes(64), counter=1)
        self.assertTrue(block.hex().startswith("10f1e7e4d13b5915500fdd1fa32071c4"))
        self.assertEqual(gw.chacha20_xor(key, nonce, cipher, counter=1), plain)

    def test_encrypted_credentials_local_only_and_delete(self):
        import tempfile
        with tempfile.TemporaryDirectory() as td:
            old_cred, old_key = gw.CREDENTIALS_PATH, gw.DEVICE_KEY_PATH
            gw.CREDENTIALS_PATH = os.path.join(td, "creds.enc.json")
            gw.DEVICE_KEY_PATH = os.path.join(td, "device.key")
            try:
                consent = {"granted": True, "grantedAt": "2026-12-13T00:00:00Z",
                           "scope": ["discover", "guest"]}
                self.assertTrue(gw.store_modem_credentials("admin", "s3cret-pw", consent))
                raw = open(gw.CREDENTIALS_PATH, encoding="utf-8").read()
                self.assertNotIn("s3cret-pw", raw)  # لا نص صريح أبداً
                user, pw, loaded = gw.load_modem_credentials()
                self.assertEqual((user, pw), ("admin", "s3cret-pw"))
                self.assertEqual(loaded["scope"], ["discover", "guest"])
                # عبث بالنص المشفر يفشل التحقق
                import json as _json
                rec = _json.loads(raw); rec["ciphertext"] = rec["ciphertext"][:-4] + "AAAA"
                open(gw.CREDENTIALS_PATH, "w", encoding="utf-8").write(_json.dumps(rec))
                self.assertIsNone(gw.load_modem_credentials())
                gw.store_modem_credentials("admin", "s3cret-pw", consent)
                self.assertTrue(gw.delete_modem_credentials())
                self.assertFalse(os.path.exists(gw.CREDENTIALS_PATH))
                self.assertFalse(os.path.exists(gw.DEVICE_KEY_PATH))
                self.assertIsNone(gw.load_modem_credentials())
            finally:
                gw.CREDENTIALS_PATH, gw.DEVICE_KEY_PATH = old_cred, old_key

    def test_consent_scope_enforcement(self):
        g = gw.Gateway({})
        g.consent = {"granted": True, "scope": ["discover"]}
        done, note = g.execute_command({"type": "guest_on", "payload": {}})
        self.assertFalse(done); self.assertIn("لا تصريح", note)
        done, note = g.execute_command({"type": "block_device", "payload": {}})
        self.assertFalse(done); self.assertIn("لا تصريح", note)
        g.consent = {"granted": False, "scope": []}
        done, note = g.execute_command({"type": "discover_router", "payload": {}})
        self.assertFalse(done); self.assertIn("لا تصريح", note)

    def test_no_password_saved_in_config(self):
        src = open(os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                "home_net_gateway.py"), encoding="utf-8").read()
        # كلمات المرور تُطلب محلياً بـ getpass ولا تدخل ملف الإعدادات
        self.assertIn("getpass.getpass", src)
        self.assertIn('"password" not in k.lower()', src)
        self.assertNotIn("modemPassword", src)


if __name__ == "__main__":
    unittest.main()
