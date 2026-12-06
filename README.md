# 对白间

对白间是一款面向游戏和故事创作者的对白编辑器，支持 Windows 和 Android。你可以像写聊天记录一样编排台词、旁白和动作，并把场景导出为 Markdown 或纯文本。

## 主要功能

- **新建和切换独立项目**，在设置中选择项目，启动时恢复上次打开的项目。
- **管理人物与场景**，为人物自定义文字头像和颜色。Windows 用右键，Android 用长按打开编辑或删除菜单。
- **编辑、排序和预览对白**，给内容添加小章节，并设置跳往其他场景或章节的链接。
- **手动或定时保存历史快照**，按项目查看和恢复历史。
- **在局域网中同步**，由 Windows 端开启共享，Android 端在同一局域网中通过地址和连接码接入。可选择覆盖方向并在确认前查看两端项目。
- **导出场景**时可通过系统对话框选择格式和保存位置。写作时可在设置中切换日间和夜间模式。

## 从源码运行

本项目使用 Flutter。建议使用已验证的 **Flutter 3.47.9 stable**，在工程目录执行 `flutter doctor -v` 检查目标平台环境。

- 在 **Windows** 上安装 Visual Studio 的“使用 C++ 的桌面开发”工作负载。若 Flutter 提示插件需要符号链接支持，在 Windows 设置中启用开发人员模式。
- 构建 **Android** 版时，通过 Android Studio 安装 Flutter 所需的 Android SDK、Command-line Tools 和 NDK，执行 `flutter doctor --android-licenses` 接受许可。连接手机或启动模拟器后，可用 `flutter devices` 查看设备 ID。

```powershell
flutter pub get
flutter run -d windows
# 运行 Android 版时，用 flutter devices 中的 Android 设备 ID 替换 DEVICE_ID
flutter run -d DEVICE_ID
```

如果 Windows 构建或测试报路径编码错误，请将工程和 Flutter SDK 放到仅含 ASCII 字符的路径，例如 `D:/dev/dialogue-studio`，然后重新运行 `flutter pub get`。

## 检查与构建

```powershell
dart format --output=none --set-exit-if-changed lib test
dart analyze lib test
flutter test
flutter build windows --release
flutter build apk --release --split-per-abi
```

Windows 构建输出位于 `build/windows/x64/runner/Release/`，分发时请保留整个目录。Android APK 位于 `build/app/outputs/flutter-apk/`。当前 Android 构建使用调试密钥，本地安装可直接使用，正式发布需配置发行签名。

应用数据保存在设备的应用文档目录。功能设计和数据结构见 [SPEC.md](SPEC.md)。
