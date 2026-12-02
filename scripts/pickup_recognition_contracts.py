"""Constructed role and invariance contracts, not independent accuracy samples.

Oracles come from explicit field roles and meaning-preserving transformations,
never parser output. New fields/notifications retain their own boundaries.
"""
from collections import Counter

ENTRIES = ("manual", "automatic", "shared_text", "image_lines")
REVIEWS = ("shared_text", "image_lines")


def generalization_contracts():
    cases = []
    family_counts = Counter()

    def add(family, text, codes, locations=None, unresolved=0, only=None):
        checks = {}
        for entry in only or ENTRIES:
            check = {"codes": codes, "outcome": "returned" if codes else "error"}
            if codes:
                if locations is not None:
                    check["locations"] = locations
                    check["location_review"] = [False] * len(codes)
                check["unresolved"] = unresolved
                if entry in REVIEWS:
                    check["accepted"] = codes
            checks[entry] = check
        index = family_counts[family]
        family_counts[family] += 1
        cases.append({"id": f"generalization/{family}/{index}",
                      "representation": "synthetic_challenge", "template_family": family,
                      "text": text, "expect": checks})

    # Literal values change, field roles stay the same, including leading zeroes/case.
    for code in ("003741", "G-09-4821", "09-18", "4612", "a18-90", "1-9-1234"):
        add("value-substitution",
            f"【快宝驿站】凭取件码{code}，前往桂树花园8号楼快递柜2号柜快递柜2-18格口取您的包裹",
            [code.upper()], ["桂树花园8号楼快递柜2号柜"])

    # One explicit address field, wrapped at every internal character boundary.
    place = "桂树花园丰巢柜边8栋快递超市"
    for index in range(1, len(place)):
        add("address-wrap",
            "【兔喜生活】您有包裹已到达桂树花园北门8栋店，取件码为3-8-2461，地址："
            + place[:index] + "\n" + place[index:], ["3-8-2461"], [place])
    place = "桂树花园8号楼1单元102室内快递柜"
    for prefix in ("地址：", "取件地址：", "领取地点："):
        for index in range(1, len(place)):
            add("explicit-address-wrap",
                f"取件码3-8-2461，{prefix}" + place[:index] + "\n" + place[index:],
                ["3-8-2461"], [place])

    # Politeness/actions and package nouns vary independently of the destination.
    place = "桂树花园8号楼快递柜2号柜"
    for instruction in ("前往", "请前往", "请您前往", "请到", "到", "至"):
        for ending in ("取您的包裹", "领取您的包裹", "取包裹"):
            add("pickup-instruction", f"【快宝驿站】凭取件码003741，{instruction}{place}{ending}",
                ["003741"], [place])

    # Role evidence excludes a date/room; a similar shape alone cannot exclude a code.
    for stamp in ("日期10-24", "日期：10-24", "10-24\n17:33", "2026-10-24 17:33",
                  "10月24日17:33", "10/24 17:33"):
        add("date-role", f"您的包裹已到北门驿站，{stamp}", [])
    for room in ("2号楼3单元1408", "2栋3单元\n1408", "3单元 1408", "2号楼1408"):
        add("room-role", f"包裹已送至桂树花园{room}", [])
    for code in ("10-24", "1408", "003741"):
        add("label-priority", f"日期10-24 17:33，已到北门驿站，取件码{code}", [code], ["北门驿站"])
    for code in ("10-24", "1408"):
        for separator in (" ", "\n"):
            add("direct-code-before-clock", f"取件码{code}{separator}17:33", [code])

    # Changing one parcel must not hide another parcel's missing code.
    for label in ("取件码", "凭码"):
        add("missing-notification",
            f"【中通】已到北门驿站，取件码1234\n【圆通】已到南门驿站，{label}****",
            ["1234"], ["北门驿站"], unresolved=1)

    # Synthetic geometry: map/status/recipient fields are not independent parcels.
    for map_status in ("已放入代收点", "已存放至代收点"):
        for recipient in ("送至 桂树花园1单元1408", "送至桂树花园1单元1408"):
            lines = [map_status, "距收货地286米", "圆通快递 000000000000001", "待取件",
                     "11-03 16:20", "取件地点：桂树花园北门驿站", "取件码3-8-2461", recipient, "号码保护中"]
            add("screenshot-sections", "\n".join(lines), ["3-8-2461"], ["桂树花园北门驿站"],
                only=("image_lines",))
            cases[-1].update(ocr_lines=lines, layout={"screen_height": 1000,
                "boxes": [[150, 50 + 30 * index, 650, 20] for index in range(len(lines))]})

    # Joining wraps must never turn two conflicting station fields into one safe place.
    for text in ("取件码1234，地址：北门驿站\n南门驿站",
                 "取件码1234，取件地址：北门驿站\n取件地址：南门驿站"):
        add("conflicting-location-fields", text, ["1234"], [None])
        for entry in ENTRIES:
            cases[-1]["expect"][entry]["location_review"] = [True]
            if entry in REVIEWS:
                cases[-1]["expect"][entry]["accepted"] = []

    for prefix in ("地址：", "取件地址：", "领取地点："):
        add("recipient-boundary", f"取件码1234，{prefix}北门驿站\n收货地址：南苑小区1单元1408",
            ["1234"], ["北门驿站"])
        add("notification-boundary",
            f"【中通】取件码1234，{prefix}北门驿站\n【圆通】已到南门驿站，取件码****",
            ["1234"], ["北门驿站"], unresolved=1)
    add("missing-location-boundary",
        "【中通】取件码1234，地址：桂树花\n园8号楼1单元102室内快递柜\n【圆通】取件码5678",
        ["1234", "5678"], ["桂树花园8号楼1单元102室内快递柜", None])
    return cases
