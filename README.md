# NR Manager

按 SIM 卡限制 iPhone 的 5G NR / 4G LTE 频段，并在控制中心显示当前驻留频段。
Per-SIM 5G NR / 4G LTE band restriction for jailbroken iPhones, plus a Control Center tile showing the serving band.

## 中文

- **逐频段选择**：在“设置 › NR Manager”中，为每张卡分别勾选要保留的 5G 与 4G 频段（只能在 iOS 已启用且基带支持的范围内缩小）。
  - 全选 = 不限制该制式；5G 全部取消 = 关闭这张卡的 5G；4G 至少保留一个频段。
- **一键应用**：一次写入完整频段表并回读校验；已启用时可直接修改再应用。
- **安全回滚**：缩小 LTE 或关闭 5G 后，若连续 30 秒无服务，自动恢复原始频段并提示。
- **恢复默认**：随时把这张卡的原始频段表写回；卸载时也会自动恢复所有卡。
- **双卡**：每张卡独立的选择与原始频段表；状态卡片同时显示两张卡的驻留频段。
- **守护进程**：重启或运营商更新导致系统还原频段时自动重新应用；没有任何限制时不常驻。

## English

- Pick, per SIM, which 5G NR and 4G LTE bands stay enabled (a subset of what iOS enables and the modem supports — never more).
  All selected = that RAT is left alone; no NR band = 5G off; at least one LTE band is required.
- Apply writes the whole band table once and verifies it by read-back; edit and re-apply at any time.
- After narrowing LTE or turning 5G off, service is watched: with no service for 30 s the original table is restored automatically.
- Restore default puts the SIM's original table back; uninstalling restores every SIM.
- A small event-driven daemon re-applies your selection when iOS resets the table (reboot, carrier update) and exits when nothing is restricted.

## Requirements / 环境

iOS 15 (tested on iPhone14,3 / iOS 15.1.1, Dopamine roothide), dual-SIM supported. Depends on CCSupport.
Packages: `roothide` (primary) and `rootless`, arm64 + arm64e, built by GitHub Actions (`.github/workflows/build.yml`).

## Layout / 结构

| Path | |
|---|---|
| `Shared/NRMCore.c` | Pure band-selection, rollback and back-off rules (unit tested) |
| `Shared/NRMEngine.m` | Per-SIM apply / restore / probation / migration, single state file |
| `Shared/NRMTelephony.m`, `NRMServing.m` | CoreTelephony access, serving-cell reader |
| `nrmanagerprefs/` | Settings page |
| `ControlCenter/` | Control Center tile |
| `maintenance-daemon/` | Event-driven LaunchDaemon |
| `package-actions/` | postinst / prerm templates |
| `tests/` | `python3 -m unittest discover -s tests` |

Files written on the device: `Preferences/com.doimty.nrmanager.plist` (state), `Preferences/com.doimty.nrmanager.lock`, and a 64 KB rotating log at `/var/tmp/com.doimty.nrmanager.log` (all inside the jailbreak root).

See [CHANGELOG.md](CHANGELOG.md).
