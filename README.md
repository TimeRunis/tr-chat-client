# TR Chat 客户端

TR Chat 的 Flutter 客户端，支持 Android、iOS 和 Windows。通过 HTTP 和 WebSocket 与 TR Chat 服务端同步私聊、群聊及附件，支持离线读取本机缓存。

[开发与构建](flutter/README.md) · [发布版本](https://github.com/TimeRunis/tr-chat-client/releases)

## 快速开始

项目通过 [FVM](https://fvm.app/) 固定 [Flutter 3.50.2](flutter/.fvmrc)。安装目标平台的开发工具后，在仓库根目录执行以下命令。

```sh
cd flutter
fvm use 3.50.2
fvm flutter pub get
fvm flutter run
```

默认服务地址指向本地开发环境。连接其他服务器时，通过 [编译参数](flutter/README.md#服务配置) 指定服务地址。
