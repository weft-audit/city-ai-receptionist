from __future__ import annotations

import hashlib
import json
import re
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
SITE = ROOT / "site"

PUBLIC_ASSET_SHA256 = {
    "assistant_mark_512.svg": "0d5f299dcc4bcf7eee62ac95b4b785ffe26108ddab0cd755c6312fb28c8d74fd",
    "knowledge_community_building.jpg": "e9e00b695c581dcbae6217b0067c646886b6c45f522a5fbefc22ff0368d01a57",
    "knowledge_community_zhiminli.jpg": "76f1d4a616cc00dd64244c91157ca884280cd2c1758d93a02ff82cdf096d98b6",
    "knowledge_east_lake.jpg": "d0e4360eb1ac57dde3f02b5be0f8564fe4c47a1e3798020d70e6e16bf4eab2a3",
    "knowledge_hubei_museum.jpg": "61a4562deb82d8ce76de58376fa6a49fb498a1b83472b87eb340d23256805496",
    "knowledge_jianghan_customs.jpg": "c36d88c8f0c56dade3645705be92285e07a98c0288372de6faf395172ee7f1e9",
    "knowledge_yangtze_bridges.jpg": "4a2476b3b0b447d13e1e98bddf54dddb3c1375877630768f2a881eaf4aea3b3c",
    "knowledge_yellow_crane.jpg": "c2cf634d81ede6c8f59b6a5ccbc0b7d27d1a48fbe75165128dc9db9fb75792a2",
}

OFFICIAL_ASSET_SHA256 = {
    "d21fdf54ef4c6c0895b9bb1a4fb71d32e11ff91111033934b1ba8b123a9ae188",
    "ad5dca78b328e229e6650647d4d7ca0887f92b50e431c049731ecceb78129735",
    "a7685271197f12f00a50608190bee19753177dc7d6f3fc26747cbcea1dcc988d",
    "13f6e9358e9e1b590aa5d15cf00199d5b29c7a2305a51f4982589641e3ad92e9",
    "eb540bf6d62357cb8a27b6c84d133b68322aab7aa96863d0abc0dd275465e34e",
    "fbe1beae6de4a67829fd1ad4d2fddc5e3639577e5b51a478b4816b6e4e822f38",
    "5a1cf78106919751f3e5413c262deb058f4c9fdc779994af2753cdbf0d4cb04c",
    "2b9df968298498258b9f90333b6a73b7ebf9eb6e4a2a4be1d2a4589639ce5bf3",
    "7886126f89c17e8a25a2625155dbd176eda70e53c574ba0ada14988e2607b42d",
    "7e520242ef19a1c40298f406f4426301d62514aeaf638ef10cf1f498c4f118a1",
    "ee95b43f8fbf8f7494cced3622e1c95944c553a235fd4725128f695f6acbd875",
    "3c2e58d36a9a8ec2b39f8faa0dbbe22cbd91c0878824803cfae8341b4fc9f231",
    "acf67f943cb3208894c1eb0cc61858e8f9bd0b8b1b7a1570f937ab62b3c1db78",
}


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


class StaticExperienceTests(unittest.TestCase):
    def test_required_files_exist_and_manifest_is_valid(self) -> None:
        for name in ("index.html", "styles.css", "app.js", "manifest.webmanifest", "README.md"):
            self.assertTrue((SITE / name).is_file(), name)
        manifest = json.loads((SITE / "manifest.webmanifest").read_text(encoding="utf-8"))
        self.assertEqual(manifest["lang"], "zh-CN")
        self.assertEqual(manifest["display"], "standalone")

    def test_static_experience_has_no_network_calls(self) -> None:
        scripts = (SITE / "app.js").read_text(encoding="utf-8")
        markup = (SITE / "index.html").read_text(encoding="utf-8")
        styles = (SITE / "styles.css").read_text(encoding="utf-8")
        for forbidden in (
            "fetch(",
            "WebSocket(",
            "XMLHttpRequest",
            "sendBeacon",
            "EventSource(",
        ):
            self.assertNotIn(forbidden, scripts)
        self.assertIsNone(re.search(r"url\(\s*['\"]?https?://", styles, re.I))
        self.assertIsNone(re.search(r"<(?:script|img|link)[^>]+(?:src|href)=['\"]https?://", markup, re.I))

    def test_static_page_declares_demo_boundary_and_session_actions(self) -> None:
        markup = (SITE / "index.html").read_text(encoding="utf-8")
        for required in (
            "静态体验",
            "不连接电脑 Host",
            "不调用模型 API",
            "不上传输入",
            'id="new-session"',
            'id="clear-session"',
            'id="clear-dialog"',
        ):
            self.assertIn(required, markup)

    def test_public_media_hashes_match_originals(self) -> None:
        for name, expected in PUBLIC_ASSET_SHA256.items():
            path = SITE / "media" / name
            self.assertTrue(path.is_file(), name)
            self.assertEqual(sha256(path), expected, name)
        self.assertFalse((SITE / "media" / "assistant_avatar.png").exists())
        for page in (SITE / "index.html", SITE / "app.js", SITE / "manifest.webmanifest"):
            self.assertNotIn("assistant_avatar", page.read_text(encoding="utf-8"))

    def test_known_official_asset_hashes_do_not_remain(self) -> None:
        matches = []
        for path in (SITE / "media").iterdir():
            if path.is_file() and sha256(path) in OFFICIAL_ASSET_SHA256:
                matches.append(path.name)
        self.assertEqual(matches, [])


if __name__ == "__main__":
    unittest.main()
