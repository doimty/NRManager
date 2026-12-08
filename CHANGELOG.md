# Changelog

## 2.0.9 (dark mode legibility)

- Settings, dark mode: text and glyphs on tinted or glass surfaces (selected bands, selected SIM, Apply, All/None, refresh, 5G/4G/status chips, Restore default, footer links) are lifted to at least 4.5:1; tertiary text goes from 30% to 50%; the indigo/teal glow is fainter, cards get a steadier fill and a 16% rim. Light mode and layout are unchanged.
  设置页深色模式：选中频段、选中 SIM、应用、全选/全不选、刷新、5G/4G/状态标签、恢复默认、页脚链接等着色文字提亮到 4.5:1 以上；三级文字由 30% 提到 50%；光晕减弱，卡片底色更稳、描边 16%。浅色模式和布局不变。
- Settings: alerts use a custom glass card matching the page (22pt corners, capsule buttons, red warning symbol for destructive actions, tap outside = cancel, never confirm) instead of the system alert.
  设置页：弹窗改为与页面一致的玻璃卡片（22pt 圆角、胶囊按钮，危险操作显示红色警示图标，点背景等于取消，不会误触确认），不再用系统弹窗。

## 2.0.8 (diagnostic log build)

- Fix: the Control Center tiles and Settings now write their log to /var/tmp/com.doimty.nrmanager.ui.log (2.0.7 only sent it to the system log; the daemon's log is root-owned).
  修复：控制中心按钮和设置页的日志写入 com.doimty.nrmanager.ui.log（2.0.7 没写进文件）。
- UI: the data-SIM tile draws 卡1/卡2 in the default system font; the band tile goes back to the 1.x look: orange text in the regular system font, always drawn unselected.
  界面：数据卡按钮改用系统默认字体；频段按钮恢复 1.x 的橙色系统字体，并始终显示为未按下状态。
- Settings: the About card is gone. The safety note now sits under the Apply card with a shield; the page ends with a centred footer: "NR Manager 2.0.8 · by doimty" and Source Code · Add Repo · Developer. Add Repo offers Sileo, Zebra, Safari or Copy URL. Long-press the byline to copy a diagnostic line (version, scheme, iOS, model).
  设置页：去掉“关于”卡片。安全说明移到“应用”卡片下方（带盾牌图标）；页底居中显示“NR Manager 2.0.8 · 由 doimty 开发”和“源代码 · 软件源 · 开发者”，“软件源”可选添加到 Sileo / Zebra、在 Safari 中打开或拷贝地址；长按署名拷贝诊断信息。
- Data SIM tile redesigned as a menu module (same family as the insulation tile): system cellular antenna glyph with a 1/2 badge (SIM 2 lit orange); tap switches; long press opens "Cellular Data" with each SIM's name and its network (5G n78 / 4G B3), the data SIM checked; tapping a row switches in place; failures show the reason in the row for 3 s instead of an alert. Timeouts 3 s call + 4 s confirm. Phone numbers are no longer logged.
  数据卡按钮改为菜单模块（与 insulation 同款）：系统蜂窝天线图标加 1/2 角标（卡 2 点亮为橙色），单击切换；长按展开“蜂窝数据”，每行显示卡名和网络（5G n78 / 4G B3），当前数据卡打勾，点选即切换；失败不弹窗，该行副标题显示原因 3 秒。日志不再记录电话号码。
- Install: routine install/uninstall notes are no longer printed (package managers show them in red); warnings still are.
  安装：不再输出常规安装提示（包管理器显示为红字），警告照常显示。

## 2.0.7 (diagnostic log build)

- Fix: in light mode the Settings cards no longer show a grey band (the soft shadow showed through the translucent glass); the card gets a faint dark hairline instead.
  修复：浅色模式下设置页卡片的灰色阴影带。
- Control Center band tile reacts at once: it shows 5G/4G from the public API immediately, reads the data SIM without forcing a measurement every 10 s, and a tap asks for a measured reading that is queued instead of dropped while another read runs.
  控制中心频段按钮：打开即显示 5G/4G，后台只读数据卡，点按强制实测且不再被丢弃。
- New Control Center tile "NR Data SIM": switches cellular data between SIM 1 and SIM 2 (experimental; uses CoreTelephonyClient setActiveUserDataSelection:completion:).
  新增控制中心按钮：主副卡蜂窝数据切换（实验性）。
- Verbose logging of tile refreshes, cell-monitor timings and data-SIM switching to /var/tmp/com.doimty.nrmanager.log.
  详细日志写入 /var/tmp/com.doimty.nrmanager.log。

## 2.0.6

- Fix: 2.0.5 gave every card the height of the one above it (section table still listed the removed header), so cards were cut off and the 5G card vanished.
  修复：2.0.5 卡片高度错位、5G 卡片消失。

## 2.0.5

- Fix: after picking bands, the Apply bar took several seconds to light up when it was scrolled out of view (cached cell shown stale until the next refresh).
  修复：选完频段后“应用”按钮要等很久才亮。

## 2.0.4

- UI: the header card is gone; the page uses the system large title, which folds into the bar on scroll. Version moves to About.
  界面：去掉顶部大图卡片，改用系统大标题（滚动时收进顶栏），版本号放在“关于”。
- About lists the jailbreak source (doimty.github.io), the author and the repository.
  “关于”新增越狱源、作者、仓库。

## 2.0.3

- Fix: right after Apply the page could say "Unapplied changes" until reopened.
  修复：应用后仍提示“有未应用的更改”，需退出重进才刷新。
- Fix: status banner icon and text are now vertically centred.
  修复：状态横幅图标与文字未对齐。

## 2.0.2

- Fix: no button on the Settings page responded (Preferences switched off interaction on the static rows hosting the controls).
  修复：设置页所有按钮按不动。
- Fix: tapping the Control Center tile made its icon flash; a tap now only refreshes the reading.
  修复：点控制中心磁贴图标闪烁。
- Uninstall waits at most 40 s for the restore instead of 150 s.
  卸载时等待恢复最多 40 秒（原 150 秒）。

## 2.0.1

- UI: Settings page redesigned in frosted glass (blurred cards over a soft adaptive gradient, tinted-glass band tiles, glass capsule buttons, sliding SIM selector, glowing status dots); 5G NR / 4G LTE / About cards fold and unfold (LTE and About start folded; fold state remembered). Control Center tile uses the same indigo accent.
  界面：设置页改为磨砂玻璃风格；5G NR / 4G LTE / 关于 可折叠（LTE 与关于默认收起，记住折叠状态）；控制中心磁贴改用相同的靛蓝色。
- Fix: band grid cards clipped their last row (row height and layout used different widths); both now use one metrics function and the measured cell width.
  修复：频段卡片最后一行被裁切。
- Fix: Settings hang on open (endless layout pass from re-applying the cell background in layoutSubviews).
  修复：打开设置时卡死。

## 2.0.0

A clean rewrite of NR Manager. / NR Manager 全面重写。

### New / 新功能
- **Per-band restriction for both 5G NR and 4G LTE**, chosen from the bands iOS already enables and the modem supports. Only ever narrows; never adds a band.
  **5G NR 与 4G LTE 均可逐频段限制**，只能在 iOS 已启用且基带支持的范围内缩小，绝不新增频段。
- **Full dual-SIM support**: each SIM (keyed by its subscription UUID) has its own selection, original-table baseline, apply / restore and safety rollback.
  **完整双卡支持**：每张卡独立的选择、原始频段表、应用/恢复与安全回滚。
- **Edit while enabled**: one Apply rebuilds the table from the saved original intersected with the new selection, in a single verified write. No off/on round trip.
  **启用中可直接修改**：一次“应用”即从原始表与新选择重建并校验，无需先关再开。
- **Safety rollback**: after a change that narrows LTE or turns 5G off, service is watched; with no service for 30 s the original table is restored automatically and you are told why.
  **安全回滚**：缩小 LTE 或关闭 5G 后会检查信号，连续 30 秒无服务即自动恢复原始频段并提示原因。
- **New Settings page**: header card, live per-SIM status chips, SIM switcher with data badge, colored band tiles with frequency hints, a clear Apply / Restore bar. Dark mode and Dynamic Type.
  **全新设置界面**：头部卡片、按卡实时状态、带“数据”标记的 SIM 切换、带频率提示的彩色频段方块、清晰的应用/恢复按钮，支持深色模式与动态字体。

### Changed / 变更
- One state file per install (`com.doimty.nrmanager.plist`) plus a lock file; the dozen pre-2.0 records are migrated (baselines first) and then deleted.
  每个安装仅保留一个状态文件与一个锁文件；旧版本的十余个记录文件会先迁移（优先原始频段表）再删除。
- The maintenance daemon is event-driven: it re-applies a selection iOS reset (reboot, carrier update) and recovers interrupted writes, with back-off and a per-boot cap; it exits when nothing is restricted. No polling.
  维护守护进程改为事件驱动：系统还原频段后自动重新应用、修复被中断的写入，有退避与每次开机上限；无限制时自动退出，不再轮询。
- Uninstalling restores every SIM's original table and removes all NR Manager files; if the restore cannot be confirmed the original tables are kept for a reinstall.
  卸载时恢复每张卡的原始频段表并删除全部文件；若无法确认恢复，则保留原始表以便重装后恢复。
- CI: macOS 15 / Xcode 16.4, roothide and rootless packages.

### Removed / 移除
- Design notes, the 100 KB progress log, the LiveCC prototype, release-evidence verifiers, the version ledger and ~460 KB of static grep tests, replaced by focused unit tests of the band-selection, rollback and packaging logic.
