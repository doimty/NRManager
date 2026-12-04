#!/usr/bin/env python3
"""Single source for the Settings strings. Writes en.lproj and zh-Hans.lproj.

Run after changing a user-facing string:  python3 scripts/strings.py
tests/test_localization.py checks every NRMLocalized key in the sources is here.
"""
from pathlib import Path

STRINGS = {
    "%lu of %lu selected": "已选 %lu / %lu",
    "5G & 4G band control, per SIM": "按 SIM 卡管理 5G / 4G 频段",
    "5G will be turned off for this SIM.": "这张卡的 5G 将被关闭。",
    "About": "关于",
    "All selected = 5G untouched. None selected = 5G off for this SIM.": "全选 = 不限制 5G；全部取消 = 关闭这张卡的 5G。",
    "All selected = LTE untouched. Keep at least one band.": "全选 = 不限制 4G；至少保留一个频段。",
    "All": "全选",
    "An earlier change was interrupted. Tap Restore default.": "上一次更改被中断。请点按“恢复默认”。",
    "An interrupted change was undone; the original bands are back.": "被中断的更改已撤销，原始频段已恢复。",
    "Applied and verified. Service confirmed.": "已应用并校验，网络服务正常。",
    "Applied and verified.": "已应用并校验。",
    "Apply this selection?": "应用这些频段？",
    "Apply": "应用",
    "Cancel": "取消",
    "Checking service %lds": "检查信号中 %ld 秒",
    "Checking service": "检查信号中",
    "Confirming the network still has service. If there is none for 30 seconds the original bands are restored automatically.":
        "正在确认网络服务。如果连续 30 秒无服务，将自动恢复原始频段。",
    "Could not apply": "无法应用",
    "Could not read SIM information.": "无法读取 SIM 信息。",
    "Could not read this SIM's band table.": "无法读取这张卡的频段表。",
    "Could not restore": "无法恢复",
    "Collapsed": "已收起",
    "Data": "数据",
    "Expanded": "已展开",
    "If the phone has no service for 30 seconds, the original bands are restored automatically.":
        "若连续 30 秒无服务，将自动恢复原始频段。",
    "Keep at least one LTE band": "请至少保留一个 LTE 频段",
    "Limiting LTE can leave you without service where those bands are not deployed.":
        "限制 LTE 后，在未部署所选频段的地方可能无服务。",
    "Live status": "实时状态",
    "NR Manager only narrows the bands iOS already enables; it never adds one. Each SIM's original table is saved on the first apply and can be restored at any time; uninstalling restores it too.":
        "NR Manager 只会缩小 iOS 已启用的频段，绝不会新增频段。每张卡的原始频段表在首次应用时保存，可随时恢复；卸载时也会自动恢复。",
    "Needs restore": "需要恢复",
    "No SIM card found.": "未找到 SIM 卡。",
    "No selectable band reported for this SIM.": "这张卡没有可选择的频段。",
    "No service": "无服务",
    "None": "清空",
    "Not inserted": "未插卡",
    "Not selected": "未选中",
    "OK": "好",
    "Original bands restored": "已恢复原始频段",
    "Original bands restored.": "已恢复原始频段。",
    "Reading SIM information…": "正在读取 SIM 信息…",
    "Refresh": "刷新",
    "Reset by system": "已被系统还原",
    "Restore default bands?": "恢复默认频段？",
    "Restore default": "恢复默认",
    "Restore": "恢复",
    "Restored automatically: no service for 30 seconds after applying. Adjust the selection and apply again.":
        "已自动恢复：应用后连续 30 秒无服务。请调整选择后再应用。",
    "Restricted": "已限制",
    "SIM %ld": "卡%ld",
    "SIM not inserted": "未插卡",
    "Searching": "搜索中",
    "Selected": "已选中",
    "System default": "系统默认",
    "The modem did not accept the selection; the original bands were restored.": "基带未接受这些频段，已恢复原始频段。",
    "The original NR and LTE band table of this SIM is written back and verified.": "将把这张卡原始的 NR 与 LTE 频段表写回并校验。",
    "The phone had no service for 30 seconds after the change, so NR Manager put the original bands back. Your selection is kept so you can adjust it.":
        "更改后手机连续 30 秒无服务，NR Manager 已恢复原始频段。你的选择已保留，可调整后再试。",
    "This SIM cannot be changed right now.": "这张卡目前无法修改。",
    "This SIM is not in the phone. Its saved restriction is kept until it is back or restored.":
        "这张卡当前未插入。它的限制记录会保留，直到重新插入或被恢复。",
    "Unapplied changes": "有未应用的更改",
    "Unknown carrier": "未知运营商",
    "Using the system band table": "正在使用系统频段表",
    "Version %@": "版本 %@",
    "Without any LTE band the phone has no service.": "没有任何 LTE 频段时手机将无服务。",
    "Writing and verifying…": "正在写入并校验…",
    "Your selection is in force": "你的选择已生效",
    "iOS reset the band table (reboot or carrier update). The daemon re-applies it automatically, or tap Apply.":
        "频段表被 iOS 还原（重启或运营商更新）。守护进程会自动重新应用，也可点按“应用”。",
    "in use": "使用中",
    "error.busy": "另一个操作正在进行，请稍后再试。",
    "error.simUnavailable": "这张 SIM 卡当前不可用。",
    "error.bandRead": "无法读取基带频段信息。",
    "error.lteEmpty": "至少需要保留一个 LTE 频段。",
    "error.outsideDomain": "所选频段不在系统允许的范围内。",
    "error.noLTE": "这张卡没有可选择的 LTE 频段。",
    "error.baselineIncompatible": "保存的原始频段表与当前基带不匹配。",
    "error.needsRecovery": "上一次更改被中断，请先恢复默认。",
    "error.persistence": "无法保存状态文件，未写入基带。",
    "error.setterFailed": "基带拒绝了这次写入。",
    "error.setterUncertain": "写入没有在规定时间内返回，结果不确定。请重新打开设置或重启后点按“恢复默认”。",
    "error.readBackMismatch": "基带回读结果与请求不一致，已尝试恢复原始频段。",
    "error.noService": "应用后无服务，已恢复原始频段。",
    "error.internal": "发生内部错误。",
}

ENGLISH_OVERRIDES = {
    "SIM %ld": "SIM %ld",
    "error.busy": "Another operation is running. Try again in a moment.",
    "error.simUnavailable": "This SIM is not available right now.",
    "error.bandRead": "The modem band table could not be read.",
    "error.lteEmpty": "At least one LTE band must stay enabled.",
    "error.outsideDomain": "The selection contains a band the system does not allow.",
    "error.noLTE": "This SIM reports no selectable LTE band.",
    "error.baselineIncompatible": "The saved original table does not match this modem.",
    "error.needsRecovery": "An earlier change was interrupted. Restore default first.",
    "error.persistence": "The state file could not be saved; nothing was written to the modem.",
    "error.setterFailed": "The modem rejected the write.",
    "error.setterUncertain": "The write did not return in time, so its result is unknown. Reopen Settings or reboot, then tap Restore default.",
    "error.readBackMismatch": "The modem did not confirm the new table; the original bands were put back.",
    "error.noService": "No service after applying; the original bands were restored.",
    "error.internal": "An internal error occurred.",
}


def escape(text: str) -> str:
    return text.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")


def write(path: Path, pairs):
    path.parent.mkdir(parents=True, exist_ok=True)
    lines = [f'"{escape(k)}" = "{escape(v)}";' for k, v in sorted(pairs.items())]
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


def main():
    root = Path(__file__).resolve().parent.parent / "nrmanagerprefs" / "Resources"
    write(root / "zh-Hans.lproj" / "NRManagerPrefs.strings", STRINGS)
    english = {key: ENGLISH_OVERRIDES.get(key, key) for key in STRINGS}
    write(root / "en.lproj" / "NRManagerPrefs.strings", english)


if __name__ == "__main__":
    main()
