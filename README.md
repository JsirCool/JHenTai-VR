# JHenTai VR · Windows x64

基于 [JHenTai](https://github.com/jiangtian616/JHenTai) 的非官方 PCVR 分支。在头显中直接使用客户端的搜索、浏览和阅读界面。支持 OpenXR、平面与曲面屏、Quest 双手操作、Real-CUGAN 超分和可选的 DA3 立体漫画。

[下载 v0.6.0](https://github.com/JsirCool/JHenTai-VR/releases/tag/v0.6.0) · [中文说明书](pcvr/使用说明书.txt) · [操作与画质设置](pcvr/README.md) · [原版介绍](README-upstream.md)

## 开始阅读

1. 在 Releases 下载文件名以 **Win64.zip** 结尾的压缩包，完整解压到可写目录。保留所有 DLL 和 data、ai、depth 文件夹。
2. 退出旧版客户端。使用 Quest 3 时，可先通过 Virtual Desktop 连接电脑，选择 VDXR 作为 OpenXR 运行时。
3. 双击 **JHVR.exe** 进入客户端，或打开 **jhentai.exe** 后按 F9 切换 VR。使用自己的账号登录。

| 操作 | Quest 3 |
| --- | --- |
| 确认 / 返回 | 左右扳机、X 或 A / Y 或 B |
| 移动屏幕 | 按住握柄移动，松开固定 |
| 大小 / 距离 | 握柄加同侧摇杆左右 / 前后 |
| 居中 / 设置 | 双击左摇杆（F7） / 按右摇杆（F8） |

进入阅读页后按 F6 切换立体效果。首次加载模型时先显示 2D。只处理可见面积最大的静态页，文字边缘可能错位。刷新率取决于头显和运行时。

## 从源码构建

推荐下载 **JHenTai-VR-0.6-Source.zip**，包含模型和运行库。Git 克隆和 GitHub 自动生成的源码压缩包不带 DA3 权重。克隆用户可从完整源码包复制 pcvr/depth/da3.onnx，或下载[同版模型](https://huggingface.co/dathouzz/da3mono-large-onnx/resolve/main/da3mono_large_fp16_v3.onnx)并重命名为该路径。SHA256 应为 0c1f9844c98e659bb11fb0f845e0324cb403fcf87ada177abb3073a5dc45e670。

准备 Flutter 3.44.8、VS 2022 C++ 桌面开发、Windows SDK 和 CMake。在项目根目录运行

```powershell
flutter pub get
flutter build windows --release -t lib/src/main.dart
```

输出在 build/windows/x64/runner/Release。详见 [OpenXR 模块与测试](pcvr/README.md)。

## English

Unofficial Windows PCVR edition of JHenTai. Extract the entire Win64 ZIP, connect your headset via OpenXR, then launch JHVR.exe. F9 toggles VR in the desktop app. F7 recenters, F8 opens settings and F6 toggles stereo on the reading page. For development, use the full Source ZIP or add the DA3 weights described above before building.

## License

保留上游 [Apache 2.0 许可](LICENSE)。本分支修改了 Windows 构建、客户端窗口、图片加载和阅读页，新增 OpenXR 与立体阅读。第三方组件和模型分别见 [OpenXR](pcvr/sdk/LICENSE)、[Real-CUGAN](pcvr/ai/LICENSE)、[DA3](pcvr/depth/NOTICE) 和 [ONNX Runtime](pcvr/depth/ORT-LICENSE.txt)。
