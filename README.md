# TR Chat 客户端

当前实现位于 [flutter](flutter/README.md)，使用 Flutter 3.50.2，支持 Android、iOS 和 Windows 工程。Vue 3 留待后续独立开发。

在项目根目录运行以下命令。VS Code 也可直接打开本目录，选择 **TR Chat** 或 **TR Chat · 离线预览**。

```powershell
Set-Location flutter
fvm use 3.50.2
fvm flutter pub get
fvm flutter run -d emulator-5554
```

正常入口根据服务器的注册方式显示“注册账号”或联系管理员的提示。服务不可达时仍可编辑地址并刷新注册方式。

从后端 v7、v8 或 v9 升级到 v10 保留已有登录。手机长按消息或在桌面右键点击消息可编辑自己的文本或撤回有权限操作的消息，见[消息同步与缓存](flutter/README.md#消息同步与缓存)。“账号与外观 → 头像与昵称”可设置个人头像，群主和管理员可在“群聊信息”中设置群头像。手机、桌面、平板构建方式见[设备登录与头像](flutter/README.md#设备登录与头像)。

在“新建会话 → 加入群聊”中输入群 ID，按群设置直接加入或留言申请。在“群聊信息”中可复制群 ID，管理员还可切换加入方式并审批申请。私聊对象和群成员的头像右下角用绿点表示在线，离线或连接中断时显示灰点。

手机和平板点输入框右侧“＋”选择图片、视频或文件。Windows 支持拖入文件，或点击回形针直接多选。输入文字时按钮切换为发送。已登录设备可离线启动，查看缓存的会话、消息和文件。恢复连接后按序号补齐缺口。退出、登录失效和退群均保留本机缓存。账号菜单和登录页的“缓存管理”支持按账号和类别清理。

预览入口使用本机样例和独立缓存，无需账号或网络。可操作搜索、筛选、私聊、邀请、建群、发消息、查看成员和外观切换。预览群 ID 101 用于体验申请加入，102 用于直接加入。预览里的在线状态和群设置只影响样例。独立的注册表单预览不会向示例地址发送请求。

```powershell
fvm flutter run -d emulator-5554 -t tool/preview.dart
fvm flutter run -d emulator-5554 -t tool/registration_preview.dart
```

## 配置与构建

- “账号与外观”中的主题模式与自定义配色按账号保存。Android 启用后台保持连接时会运行前台服务，详见[消息通知与后台运行](flutter/README.md#消息通知与后台运行)。
- 本项目通过 [flutter/.fvmrc](flutter/.fvmrc) 固定版本。其他项目可在各自的 `pubspec.yaml` 目录运行 `fvm use 3.24.2`，无需修改全局 PATH。
- [构建和签名](flutter/README.md#构建和签名)包括 Android 本地签名与手动触发的 iOS 无签名构建。
