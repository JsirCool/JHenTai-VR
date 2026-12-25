# JHenTai VR 部署与开发指南

这是 JHenTai 的 Windows x64 PCVR 分支。Flutter 客户端继续负责账号、搜索、画廊和阅读，C++ OpenXR 程序负责头显显示、手柄输入和页面图层。项目通过本机进程调用模型，不将阅读图片发给推理服务。

## 直接运行

1. 从 [GitHub Releases](https://github.com/JsirCool/JHenTai-VR/releases) 下载 Windows x64 压缩包并完整解压。保留 `JHVR.exe`、`jhentai.exe`、`data`、`ai`、`depth` 和相邻 DLL。
2. 在 Windows 安装好头显串流软件及显卡驱动。Quest 3 使用 Virtual Desktop 时，连接电脑后选择可用的 VDXR OpenXR runtime。
3. 运行 `JHVR.exe`。如果先开了 JHenTai 桌面客户端，按 F9 切换到 PCVR。第一次登录仍使用自己的客户端账号。

仓库的 `master` 分支保存最新源代码。Release 中现有 `v0.6.0` 是已发布的可执行包版本，源代码可能比该包更新。GitHub 自动生成的 Source code zip 等同于仓库源码快照，不包含未跟踪的大模型权重。

## 从源码构建

### 环境

- Windows 10/11 x64
- Flutter 3.44.8 stable 和 Flutter 支持的 Dart SDK
- Visual Studio 2022，安装“使用 C++ 的桌面开发”工作负载
- Windows 10/11 SDK、CMake、Git
- 有线或串流连接的 OpenXR 头显。开发基础客户端不要求 NVIDIA 显卡。MoGe-3 和 SHARP 可选路径需要本机 CUDA PyTorch。

### 构建命令

在仓库根目录执行：

```powershell
flutter doctor -v
flutter pub get
flutter analyze
flutter build windows --release -t lib/src/main.dart
```

完整客户端会通过 `windows/CMakeLists.txt` 构建 `pcvr/JHVR.exe` 及 DirectML 深度进程。输出位于：

```text
build/windows/x64/runner/Release/
```

直接运行输出目录中的 `JHVR.exe`。要分发 Windows zip，请打包整个 `Release` 目录，不能只打包 exe。默认 CMake 配置使用仓库已有的 Real-CUGAN CLI，并允许无 DA3 权重完成构建。安装 DA3 权重后，深度立体功能才可用。

### 安装 DA3 模型

运行以下脚本。它从 Hugging Face 下载 671 MB 的 FP16 ONNX 权重，验证 SHA-256 后放入 `pcvr/depth/da3.onnx`。该文件被 `.gitignore` 排除，请为自己的部署包单独保存。

```powershell
powershell -ExecutionPolicy Bypass -File pcvr/install_da3_model.ps1
flutter build windows --release -t lib/src/main.dart
```

模型说明和上游声明见 [DA3 模型卡](https://huggingface.co/dathouzz/da3mono-large-onnx)。SHA-256 为 `0c1f9844c98e659bb11fb0f845e0324cb403fcf87ada177abb3073a5dc45e670`。

## 模型与功能

| 名称 | 运行方式 | 默认情况 | 画质/速度控制 | 安装位置 |
| --- | --- | --- | --- | --- |
| **DA3 Mono Large FP16** | ONNX Runtime DirectML，单页相对深度估计 | 默认可选深度模型 | 518 × 518 输入，易部署，不需 Python | `pcvr/depth/da3.onnx`，下载脚本获取 |
| **MoGe-3 ViT-L** | Python + CUDA + MoGe-3 | 可选 | 细化 0–7 次，推理等级 0–9；默认 3 次、等级 7 | `depth/moge3/model.pt` |
| **MoGe-3 ViT-G** | Python + CUDA + MoGe-3 | 可选 | 细化 0–7 次，推理等级 0–9；默认 5 次、等级 9，显存和首屏等待更高 | `depth/moge3/vitg.pt` |
| **Apple SHARP** | Python + CUDA，推理出场景后转为漫画双眼深度/视差 | 实验选项 | 快速和原画质；不是通用自由漫游模型 | `depth/sharp/`，用户自行安装 |
| **SHARP 3DGS** | Apple SHARP 推理 + C++ OpenXR/D3D11 双眼高斯渲染 | 实验选项 | 小幅视点变化的立体场景 | 同 SHARP |
| **Real-CUGAN NCNN Vulkan 2×** | 漫画页图片超分 | VR 会话默认开启 | models-se / 2×，支持预读和缓存 | `pcvr/ai/` 已包含 CLI 与模型 |
| **JhSr 常驻超分进程** | 编译链接 Real-CUGAN 源码和 ncnn SDK | 可选构建优化 | 常驻 Vulkan，避免每页启动 CLI | 构建时生成到 `ai/` |

OpenXR 运行时的画面刷新率由头显、VD/SteamVR runtime 和其帧率设置共同决定。PCVR 客户端会请求运行时可用的较高刷新率，并报告 XR 调度、提交和内容更新时间。静止图片内容 fps 低不代表头显停止刷新。

### MoGe-3 ViT-L 与 ViT-G

详细权重版本、校验值和兼容依赖见 [MoGe-3 指南](pcvr/MoGe3.md)。模型权重采用 CC BY-NC-SA 4.0，代码与权重适用不同许可。不要把本机 `python.txt`、CUDA 环境或大权重提交到 Git。

简要目录结构：

```text
build/windows/x64/runner/Release/depth/
├── moge_worker.py
├── depth_encode.py
├── moge_sparse.py
└── moge3/
    ├── python.txt       # UTF-8 无 BOM 的 python.exe 绝对路径
    ├── model.pt         # MoGe-3 ViT-L 权重
    ├── vitg.pt          # 可选 MoGe-3 ViT-G 权重
    ├── repo/moge/       # MoGe 源码包
    └── utils/           # utils3d-moge 源码包
```

按 [MoGe-3 指南](pcvr/MoGe3.md) 获取对应 pinned revision 源码和权重，再将构建输出中的 `moge_worker.py`、`moge_sparse.py`、`depth_encode.py` 放入 `depth`。运行 `py -3.12 pcvr/prepare_moge.py <moge3目录>` 后启动应用。CUDA Python 和它的依赖只需在本机安装一次。

### Apple SHARP 与 3DGS

SHARP 需要独立安装 Apple 代码、权重及 CUDA Python。普通源码构建不会自动打开 SHARP。按 `pcvr/research/SHARP.md` 的可复现步骤建立本机研究环境，并用 `--dart-define=JHVR_RESEARCH=true` 构建；测试版仍不会把 SHARP 权重上传到 Git。

Apple 将模型许可限定为非商业科学研究及学术开发活动，并明确排除产品开发、商业产品或服务。ViT-L/G 权重另有 CC BY-NC-SA 4.0 条款。下载和使用者需自行阅读对应的上游许可。SHARP 模式属于实验研究路径，不是标准构建的可复用生产依赖。

## 可选的常驻 Real-CUGAN 构建

普通克隆会使用 `pcvr/ai/realcugan-ncnn-vulkan.exe`。如需构建单独的常驻 `JhSr.exe`，先自行取得 Real-CUGAN 源码及匹配的 Windows x64 shared ncnn SDK，再在 PowerShell 设置源码目录：

```powershell
$env:JHVR_CUGAN_SOURCE = 'D:\src\realcugan-ncnn-vulkan\src'
$env:JHVR_NCNN_ROOT = 'D:\sdk\ncnn\x64'
flutter build windows --release -t lib/src/main.dart
```

`JHVR_CUGAN_SOURCE` 指向包含 `realcugan.cpp` 的源码目录；`JHVR_NCNN_ROOT` 需包含 `include/ncnn`、`lib/ncnn.lib`、`bin/ncnn.dll`。构建后确认 `JhSr.exe` 和 `ncnn.dll` 位于输出 `ai` 文件夹。SDK 与源码版本需要由部署者确定。构建时须按各自许可证保留 [Real-CUGAN](https://github.com/nihui/realcugan-ncnn-vulkan) 和 [ncnn](https://github.com/Tencent/ncnn) 声明。

## 缓存、设置和故障排查

默认深度缓存保留 7 天。新环境缓存写入 `%LOCALAPPDATA%\JHenTai-VR\Cache`。可以设置 `JHVR_CACHE_DIR` 覆盖缓存根目录。例如：

```powershell
$env:JHVR_CACHE_DIR = 'E:\JHenTai-VR-Cache'
```

有 VR 调度和内容掉帧时，先查看 F8 的帧率统计。模型首次加载会明显慢于后续页。高精度 ViT-G 或 SHARP 加载前需检查可用显存。可切换 ViT-L 或 DA3。超分对原始页面不够大、超过图片像素限制、模型处理失败时会显示原图。

虚拟窗口拖动会复用现有页面图像来保持手势连贯。松开后恢复图像更新和 AI 排队。手柄处于追踪丢失时，松开后重新抓取以重新建立参考位姿。

## 开发与测试

```powershell
flutter test test/search_results_test.dart
flutter test test/vr_page_turn_test.dart test/vr_preload_test.dart test/vr_rapid_turn_test.dart
flutter test test/vr_surface_test.dart
flutter test test/vr_depth_test.dart
```

部分深度集成测试需要单独安装模型，并设置 `JHVR_TEST_MOGE`、`JHVR_TEST_SHARP` 等环境变量。测试条件和 OpenXR 原生检查见 [PCVR 开发说明](pcvr/README.md)。在线网站访问、Quest 头显和无线网络测试不能由离线自动化覆盖。

## 许可

项目源代码沿用上游 Apache-2.0，随包组件有各自许可证。源代码发布不代表所有模型权重的许可证都相同。先阅读 [DA3](pcvr/depth/README.md)、[MoGe-3](pcvr/MoGe3.md)、[SHARP](pcvr/research/SHARP.md)、[Real-CUGAN](pcvr/ai/LICENSE)、[ncnn](pcvr/sr/NCNN-LICENSE.txt) 和 [OpenXR SDK](pcvr/sdk/LICENSE) 许可。代码协作约定见 [CONTRIBUTING.md](CONTRIBUTING.md)。
