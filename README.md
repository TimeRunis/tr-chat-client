<h1 align="center">
  <img src="flutter/android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png" width="56" alt=""><br>
  TR Chat
</h1>

<p align="center">适用于 Android、iOS 和 Windows 的 Flutter 聊天客户端</p>

<p align="center">
  <a href="https://github.com/TimeRunis/tr-chat-client/releases">下载客户端</a> ·
  <a href="#快速开始">快速开始</a> ·
  <a href="flutter/README.md">开发与构建</a>
</p>

<p align="center">
  <a href="assets/readme/windows.gif"><img src="assets/readme/windows.gif" width="70%" alt="Windows 浅色双栏界面，在群聊中查看照片并发送消息"></a>
  <a href="assets/readme/mobile.gif"><img src="assets/readme/mobile.gif" width="28%" alt="移动端深色界面，筛选未读会话并打开私聊"></a>
</p>

<p align="center">
  <sub>Windows 端发送群消息 · 移动端筛选未读会话 · 账号与消息均为模拟数据</sub>
</p>

TR Chat 支持私聊和群聊，可跨设备同步消息、图片、视频和文件。离线时也能查看本机已缓存的聊天记录和附件。

## 快速开始

打开登录页右上角的「服务器设置」，选择协议，填写 TR Chat 服务端的地址和端口。点击「测试连接」，成功后保存设置并登录。如果服务端开放注册，也可以在登录页创建账号。

### 从源码运行

安装 [FVM](https://fvm.app/) 和目标平台的开发工具后，在仓库根目录执行以下命令。项目使用 [Flutter 3.50.2](flutter/.fvmrc)。

```sh
cd flutter
fvm use 3.50.2
fvm flutter pub get
fvm flutter run
```

默认连接本地开发环境。要在构建时指定其他服务地址，参见[服务配置](flutter/README.md#服务配置)。
