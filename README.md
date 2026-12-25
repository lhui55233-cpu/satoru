# Satoru

Satoru 是基于开源项目 [dsh-go](https://github.com/ccch1mneyyy/dsh-go) 改的手机壳，管界面；DSH 引擎管模型调用、工具执行、文件、终端、插件、会话与权限。删掉的是壳上用不上的功能（酒馆、伙伴小屋、鲸屿、论坛、蜂巢页面、DS Bot 页面、自动更新、彩蛋与求星等），留下的功能都要真能用。

## 出处与许可

- 上游项目：dsh-go，作者 ccch1mneyyy，仓库 https://github.com/ccch1mneyyy/dsh-go 。原作者版权与出处保留，见 `LICENSE` 与 `THIRD_PARTY_NOTICES.md`。
- 本项目按 **AGPL-3.0** 发布，与上游一致。分发 APK 等二进制时，必须同时提供与该二进制对应的完整源码（公开仓库链接随发布页给出），并保留版权与许可说明。只在本机自用、不分发时无此义务。
- 插件市场仍是上游 dsh-go 的市场（go.chimneys.ai），不是 Satoru 自有源；界面与文档中已明示。自动更新已整删，Satoru 不会从上游服务器更新自己。

## 包名与迁移

- 正式包名 `app.satoru`，测试包 `app.satoru.test`（与正式包并存）。
- 旧测试包是 `io.github.ccch1mneyyy.dsh_app.test`。换包名等于全新应用：旧包数据不会自动迁移，覆盖安装也不行。迁移前先在旧包里备份配置（个人页电脑页签一键备份），装新包后恢复；会话与插件数据按备份范围恢复，API key 等密钥不进备份、需重新填。

## 签名

正式 release 构建必须有 release keystore：缺 `app/android/key.properties`（或环境变量 `SATORU_STORE_FILE` / `SATORU_STORE_PASSWORD` / `SATORU_KEY_ALIAS` / `SATORU_KEY_PASSWORD`）时构建直接报错，不回退 debug 签名。`app/android/key.properties.example` 是占位模板，真实密码不进仓库。测试包（side/run）仍可用 debug 签名。keystore 文件请离线备份两份，丢了将无法覆盖升级已发布版本。

## 权限说明

权限只在用到时申请，首次使用有说明页（设置里的后台保护指南等）。主要项：网络与前台服务（引擎常驻）、开机自启（引擎自动拉起，可关）、通知、录音（语音输入/通话）、相机（扫码配对）、悬浮窗（桌宠与读屏，默认关）、日历读取（手机操控查日程时）、粗略/后台定位与使用情况访问与写安全设置（可选的后台保护，默认关，不开不用）、共享存储（可选的访问手机文件模式）。应用内更新已删，不再申请安装应用权限。

## 平台

当前只声明支持 Android（arm64）。iOS/鸿蒙代码仍在仓库中，未真机验证，属实验性。
