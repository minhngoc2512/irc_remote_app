"""Generates EzRemote/Resources/<lang>.lproj/{Localizable,InfoPlist}.strings.

Shared UI strings come from android/i18n/strings.py (edit translations there); the few
iOS-only strings are below. Run `python3 ios/gen_strings.py` after changing either.
Columns: en, vi, ja, ko, hi, th, lo, id.
"""
import importlib.util
import re
from pathlib import Path

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("android_strings", HERE.parent / "android" / "i18n" / "strings.py")
android = importlib.util.module_from_spec(spec)
spec.loader.exec_module(android)

LANGS = android.LANGS
LPROJ = {"en": "en", "vi": "vi", "ja": "ja", "ko": "ko", "hi": "hi", "th": "th", "lo": "lo", "id": "id"}

IOS = {
    "ios_wifi_only": [
        "iPhone has no infrared blaster, so EzRemote controls TVs over Wi-Fi: Android TV / Google TV and LG webOS.",
        "iPhone không có cổng hồng ngoại nên EzRemote điều khiển TV qua Wi-Fi: Android TV / Google TV và LG webOS.",
        "iPhoneには赤外線ポートがないため、EzRemoteはWi-Fi経由でテレビを操作します（Android TV / Google TV、LG webOS）。",
        "iPhone에는 적외선 송신기가 없어 EzRemote는 Wi-Fi로 TV를 제어합니다: Android TV / Google TV, LG webOS.",
        "iPhone में इन्फ्रारेड ब्लास्टर नहीं है, इसलिए EzRemote Wi-Fi से TV चलाता है: Android TV / Google TV और LG webOS.",
        "iPhone ไม่มีพอร์ตอินฟราเรด EzRemote จึงควบคุมทีวีผ่าน Wi-Fi: Android TV / Google TV และ LG webOS",
        "iPhone ບໍ່ມີພອດອິນຟາເຣດ, EzRemote ຈຶ່ງຄວບຄຸມໂທລະທັດຜ່ານ Wi-Fi: Android TV / Google TV ແລະ LG webOS.",
        "iPhone tidak punya pemancar inframerah, jadi EzRemote mengontrol TV lewat Wi-Fi: Android TV / Google TV dan LG webOS.",
    ],
    "ios_empty_title": [
        "Control your TV with your iPhone", "Điều khiển TV bằng iPhone", "iPhoneでテレビを操作", "iPhone으로 TV 제어",
        "अपने iPhone से TV चलाएं", "ควบคุมทีวีด้วย iPhone", "ຄວບຄຸມໂທລະທັດດ້ວຍ iPhone", "Kontrol TV dengan iPhone",
    ],
    "ios_empty_body": [
        "Add a TV on the same Wi-Fi as this iPhone. Android TV pairs with a code shown on the TV; LG asks you to accept on the TV.",
        "Thêm TV đang dùng chung Wi-Fi với iPhone. Android TV ghép nối bằng mã hiện trên TV; TV LG sẽ hỏi bạn chấp nhận trên TV.",
        "このiPhoneと同じWi-Fiにあるテレビを追加します。Android TVはテレビに表示されるコードでペアリングし、LGはテレビ上で許可します。",
        "이 iPhone과 같은 Wi-Fi에 있는 TV를 추가하세요. Android TV는 TV에 표시된 코드로 페어링하고, LG는 TV에서 수락합니다.",
        "इस iPhone वाले Wi-Fi पर मौजूद TV जोड़ें। Android TV, TV पर दिखे कोड से जुड़ता है; LG में TV पर स्वीकार करना होता है।",
        "เพิ่มทีวีที่อยู่ใน Wi-Fi เดียวกับ iPhone นี้ Android TV จับคู่ด้วยรหัสที่แสดงบนทีวี ส่วน LG ให้กดยอมรับบนทีวี",
        "ເພີ່ມໂທລະທັດທີ່ຢູ່ໃນ Wi-Fi ດຽວກັນກັບ iPhone ນີ້. Android TV ຈັບຄູ່ດ້ວຍລະຫັດທີ່ສະແດງເທິງໂທລະທັດ; LG ໃຫ້ກົດຍອມຮັບເທິງໂທລະທັດ.",
        "Tambahkan TV yang tersambung ke Wi-Fi yang sama dengan iPhone ini. Android TV dipasangkan dengan kode di layar TV; LG meminta Anda menerima di TV.",
    ],
    "ios_webos_none": [
        "No LG TV found. Turn the TV on, check Local Network access for EzRemote in Settings → Privacy & Security, then scan again.",
        "Không tìm thấy TV LG. Hãy bật TV, kiểm tra quyền Mạng cục bộ của EzRemote trong Cài đặt → Quyền riêng tư & Bảo mật, rồi quét lại.",
        "LGテレビが見つかりません。テレビの電源を入れ、設定 → プライバシーとセキュリティ でEzRemoteのローカルネットワークを許可してから再検索してください。",
        "LG TV를 찾지 못했습니다. TV를 켜고 설정 → 개인정보 보호 및 보안에서 EzRemote의 로컬 네트워크 접근을 확인한 뒤 다시 검색하세요.",
        "कोई LG TV नहीं मिला। TV चालू करें, सेटिंग्स → गोपनीयता और सुरक्षा में EzRemote के लिए लोकल नेटवर्क अनुमति जांचें, फिर दोबारा खोजें।",
        "ไม่พบทีวี LG เปิดทีวี ตรวจสอบสิทธิ์เครือข่ายเฉพาะที่ของ EzRemote ใน การตั้งค่า → ความเป็นส่วนตัวและความปลอดภัย แล้วค้นหาอีกครั้ง",
        "ບໍ່ພົບໂທລະທັດ LG. ເປີດໂທລະທັດ, ກວດສອບສິດເຄືອຂ່າຍທ້ອງຖິ່ນຂອງ EzRemote ໃນ ການຕັ້ງຄ່າ → ຄວາມເປັນສ່ວນຕົວ ແລະ ຄວາມປອດໄພ, ແລ້ວຊອກຫາອີກຄັ້ງ.",
        "Tidak ada TV LG ditemukan. Nyalakan TV, periksa akses Jaringan Lokal untuk EzRemote di Pengaturan → Privasi & Keamanan, lalu pindai lagi.",
    ],
    "ios_wol_unknown": [
        "The TV's MAC address for turning it on isn't known yet. Turn the TV on with its remote once while EzRemote is connected.",
        "Chưa biết địa chỉ MAC để bật TV. Hãy bật TV bằng remote một lần khi EzRemote đang kết nối.",
        "テレビを起動するためのMACアドレスがまだ分かりません。EzRemoteの接続中に一度リモコンでテレビをつけてください。",
        "TV를 켜는 데 필요한 MAC 주소를 아직 모릅니다. EzRemote가 연결된 상태에서 리모컨으로 TV를 한 번 켜세요.",
        "TV चालू करने के लिए उसका MAC पता अभी पता नहीं है। EzRemote कनेक्ट रहते हुए एक बार रिमोट से TV चालू करें।",
        "ยังไม่ทราบที่อยู่ MAC สำหรับเปิดทีวี เปิดทีวีด้วยรีโมทหนึ่งครั้งขณะที่ EzRemote เชื่อมต่ออยู่",
        "ຍັງບໍ່ຮູ້ທີ່ຢູ່ MAC ສຳລັບເປີດໂທລະທັດ. ເປີດໂທລະທັດດ້ວຍຣີໂໝດໜຶ່ງເທື່ອໃນຂະນະທີ່ EzRemote ເຊື່ອມຕໍ່ຢູ່.",
        "Alamat MAC untuk menyalakan TV belum diketahui. Nyalakan TV dengan remote sekali saat EzRemote terhubung.",
    ],
    "mic_denied": [
        "Microphone access is off. Allow it for EzRemote in Settings.",
        "Quyền micro đang tắt. Hãy cho phép EzRemote trong Cài đặt.",
        "マイクへのアクセスがオフです。設定でEzRemoteを許可してください。",
        "마이크 접근이 꺼져 있습니다. 설정에서 EzRemote를 허용하세요.",
        "माइक्रोफ़ोन अनुमति बंद है। सेटिंग्स में EzRemote को अनुमति दें।",
        "ปิดการเข้าถึงไมโครโฟนอยู่ อนุญาตให้ EzRemote ในการตั้งค่า",
        "ການເຂົ້າເຖິງໄມໂຄຣໂຟນປິດຢູ່. ອະນຸຍາດໃຫ້ EzRemote ໃນການຕັ້ງຄ່າ.",
        "Akses mikrofon nonaktif. Izinkan EzRemote di Pengaturan.",
    ],
}

INFO_PLIST = {
    "NSLocalNetworkUsageDescription": [
        "EzRemote finds and controls TVs on your Wi-Fi.",
        "EzRemote tìm và điều khiển TV trong mạng Wi-Fi của bạn.",
        "EzRemoteはWi-Fi上のテレビを検出して操作します。",
        "EzRemote가 Wi-Fi의 TV를 찾아 제어합니다.",
        "EzRemote आपके Wi-Fi पर TV खोजता और चलाता है।",
        "EzRemote ค้นหาและควบคุมทีวีใน Wi-Fi ของคุณ",
        "EzRemote ຊອກຫາ ແລະ ຄວບຄຸມໂທລະທັດໃນ Wi-Fi ຂອງທ່ານ.",
        "EzRemote menemukan dan mengontrol TV di Wi-Fi Anda.",
    ],
    "NSMicrophoneUsageDescription": [
        "Your voice is streamed to the TV's assistant while you talk.",
        "Giọng nói được gửi tới trợ lý của TV trong lúc bạn nói.",
        "話している間、音声をテレビのアシスタントに送信します。",
        "말하는 동안 음성이 TV 어시스턴트로 전송됩니다.",
        "बोलते समय आपकी आवाज़ TV के असिस्टेंट को भेजी जाती है।",
        "เสียงของคุณจะถูกส่งไปยังผู้ช่วยของทีวีขณะที่คุณพูด",
        "ສຽງຂອງທ່ານຈະຖືກສົ່ງໄປຫາຜູ້ຊ່ວຍຂອງໂທລະທັດໃນຂະນະທີ່ທ່ານເວົ້າ.",
        "Suara Anda dikirim ke asisten TV saat Anda berbicara.",
    ],
}


def ios_format(text: str) -> str:
    """Android %1$s / %1$d -> Foundation %1$@ / %1$ld."""
    text = re.sub(r"%(\d+\$)?s", lambda m: f"%{m.group(1) or ''}@", text)
    return re.sub(r"%(\d+\$)?d", lambda m: f"%{m.group(1) or ''}ld", text)


def quote(text: str) -> str:
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'


def write(path: Path, entries: dict, index: int, convert=True):
    lines = ["/* Generated by ios/gen_strings.py: edit translations there or in android/i18n/strings.py. */"]
    for key, values in entries.items():
        assert len(values) == len(LANGS), key
        value = ios_format(values[index]) if convert else values[index]
        lines.append(f"{quote(key)} = {quote(value)};")
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


def main():
    res = HERE / "EzRemote" / "Resources"
    for i, lang in enumerate(LANGS):
        folder = res / f"{LPROJ[lang]}.lproj"
        folder.mkdir(parents=True, exist_ok=True)
        write(folder / "Localizable.strings", {**android.S, **IOS}, i)
        write(folder / "InfoPlist.strings", INFO_PLIST, i, convert=False)
    print(f"{len(android.S) + len(IOS)} strings x {len(LANGS)} languages")


if __name__ == "__main__":
    main()
