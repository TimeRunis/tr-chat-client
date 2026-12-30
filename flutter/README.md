# TR Chat · Flutter 开发指南

先按[快速开始](../README.md#快速开始)准备环境。以下命令均在 `flutter/` 目录执行，应用入口为 [lib/main.dart](lib/main.dart)。

## 服务配置

| 编译参数 | 用途 | 默认值 |
| --- | --- | --- |
| `TR_CHAT_URL` | 服务根地址，可包含反向代理路径前缀 | Android 为 `http://10.0.2.2:8080`，其他平台为 `http://127.0.0.1:8080` |
| `TR_CHAT_DEVICE_TYPE` | Android 和 iOS 登录类别，支持 `mobile`、`tablet` | 移动端为 `mobile`，Windows 固定为 `desktop` |

通过 `--dart-define=TR_CHAT_URL=服务根地址` 为 `flutter run` 或 `flutter build` 指定设备可访问的 URL。客户端自动追加 `/api/v1` 和 `/ws/v1`，反向代理须支持 WebSocket 升级。生产环境使用 HTTPS 和 WSS，保持证书校验开启。

## 代码结构

| 目录 | 职责 |
| --- | --- |
| [lib/ui](lib/ui) | 聊天业务组件（气泡、输入区、媒体网格、窗口框架等）；通用组件、主题和动效由 [tr_flutter_ui](https://github.com/TimeRunis/tr-flutter-ui) 提供 |
| [lib/features](lib/features) | 业务页面与交互 |
| [lib/application](lib/application) | 会话状态、消息收发和应用生命周期 |
| [lib/domain](lib/domain) | 领域模型、权限与消息时间线 |
| [lib/data](lib/data) | 网络协议、增量同步和本地存储 |
| [test](test) | 单元测试、组件测试和接口测试 |

## 同步与存储

[会话仓库](lib/data/chat_repository.dart)按 `membershipId` 隔离消息。历史记录按 `seq` 补齐缺口，编辑和撤回按 `changeSeq` 同步。私聊删除后，对方的只读会话仅访问本机记录。重新建立私聊会获得新的成员身份。

登录凭据和待发队列使用系统安全存储。消息与附件索引按服务器和账号分开，保存在应用私有目录的 SQLite 数据库中，数据库未额外加密。退出登录和成员身份失效均保留本地缓存，清理由用户主动发起。

[附件上传](lib/data/chunk_upload.dart)按服务端返回的分片大小和偏移量续传。直传使用独立的 HTTP 客户端，聊天服务的凭据仅发送到聊天服务。

## 检查

```sh
fvm dart format --output=none --set-exit-if-changed lib test tool
fvm flutter analyze --no-pub lib test tool
fvm flutter test --no-pub
```

## 构建与签名

### Android

使用 JDK 21 运行 Gradle，Java 和 Kotlin 的编译目标为 17。[Gradle 配置](android/app/build.gradle.kts)从 `android/key.properties` 读取 `storeFile`、`storePassword`、`keyAlias` 和 `keyPassword`。密钥路径相对于 `android/`，建议将密钥保存在 `android/signing/` 并单独备份。签名配置与密钥仅在本地保存。

```sh
fvm flutter build apk --release
fvm flutter build apk --release --dart-define=TR_CHAT_DEVICE_TYPE=tablet
```

两条命令分别构建手机包和平板包，输出目录为 `build/app/outputs/flutter-apk/`。连续构建前先保存上一份 APK。缺少签名配置时生成未签名包，覆盖安装要求签名一致。

### Windows

需要 Visual Studio 的「使用 C++ 的桌面开发」工作负载。

```sh
fvm flutter build windows --release
```

将 `build/windows/x64/runner/Release/` 中的 `tr_chat.exe`、运行所需的 DLL 和完整的 `data/`（含 `tr_chat_update.exe`）放到 ZIP 的 `TR Chat/` 目录下。分发时一并提供 x64 版 Visual C++ 运行库。

### iOS

最低支持 iOS 16。[iOS 工作流](../.github/workflows/ios.yml)仅支持手动触发。无签名产物 `tr-chat-ios-mobile-unsigned.ipa` 或 `tr-chat-ios-tablet-unsigned.ipa` 保留 7 天。真机安装与商店发布需要 Apple 签名和描述文件。

## 发布更新

[更新服务](lib/data/app_update.dart)读取 GitHub Releases 的最新正式版本。标签使用与 [pubspec.yaml](pubspec.yaml) 对应的语义化版本号，可带 `v` 前缀。仅递增 `+` 后的构建号不会触发更新。

- Android 使用通用正式 APK，平板包文件名需包含 `tablet`。
- Windows x64 使用 `tr-chat-<版本号>-windows-x64.zip`。客户端在程序目录内解压，等待当前窗口退出后替换程序文件并重启。更新时目录需可写，且同一目录下只能运行一个实例。
- iOS 仅提供 GitHub 发布页链接。

客户端按 GitHub 提供的文件大小和 SHA-256 校验更新包。缺少可校验的更新包时，更新入口指向发布页。

## 素材许可

应用图标取自 [Lucide](https://lucide.dev/license)。媒体素材取自 MDN 的 [CC0 图片与视频](https://github.com/mdn/interactive-examples/tree/main/live-examples/media)，许可见 [MDN interactive examples](https://github.com/mdn/interactive-examples/blob/main/LICENSE)。
