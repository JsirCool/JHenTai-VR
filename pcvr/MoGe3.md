# MoGe-3 ViT-G / ViT-L 本机版

退出旧版，连接头显并启动 JHVR.exe。进入漫画后按 F6 开启立体，按右摇杆或 F8 打开设置。选择 ViT-G、ViT-L 或 DA3，关闭面板才开始计算。立体阅读每次启动须手动开启。面板打开时暂时显示平面画面。

ViT-G 默认 5 次细化、推理分辨率等级 9。ViT-L 默认 3 次、等级 7。两个模型都可调 0～7 次、等级 0～9。设置会记住上次选择。0 次表示仅运行基础预测。两者均用 FP16 自动混合精度，几何输出转为 FP32，每次处理一张图。调整参数会清空旧深度并重新加载模型，暂时显示 2D。显存不足时可切回 ViT-L 或 DA3。

再次打开设置查看当前页的模型、完成次数、等级、耗时和推理进程 PyTorch 峰值分配量（MiB）。首次加载耗时包括加载权重，不含启动 Python 的时间。峰值不含其他程序或驱动占用。只处理可见面积最大的静态漫画页。双手任一摇杆左/下翻下一页，右/上翻上一页。双击左摇杆居中。

本机通过 CUDA 实现稀疏卷积、池化和上采样。保留图片宽高比，ViT-G 按 840² 像素预算输入，输出 840×840 的 8 位逆深度图。ViT-L 使用 518²。使用严格权重匹配与细化器执行计数，关闭逐步几何结果输出。依赖本机 Python，不能单独复制 EXE 运行。

## 开发者复现

在构建输出的 depth 下保留 moge_worker.py，创建 moge3 子目录。下列相对路径以该子目录为准，不要把本机 python.txt 和权重提交到 Git。

- python.txt 写入支持 CUDA 的 python.exe 绝对路径（UTF-8 无 BOM）。本机 PyTorch 2.10.0+cu130。需 torchvision、numpy、scipy、opencv、huggingface_hub 等 MoGe 推理依赖。
- model.pt 使用 [微软 MoGe-3 ViT-L](https://huggingface.co/microsoft/moge-3-vitl/tree/cad1078e31a8f138e2d36af43f456832294eb814) 原始权重，CC BY-NC-SA 4.0。SHA256 为 9b41b7b9f65ad80aab7ad686f5e9cc0d1fd33f1964022618dfbcd52fc1fb7925。
- repo 目录使用 [MoGe](https://github.com/microsoft/MoGe/tree/7ff472ddecc2f05fa2efc5396337b3e0de5f7247) 的 moge 包和 LICENSE。将 moge/model/v3.py 顶层的 from .modules.sparse_unet import Sparse3DUNet 移入 if refiner is not None 分支开头，延迟导入。
- utils 目录使用 [utils3d-moge](https://github.com/EasternJournalist/utils3d-moge/tree/62f09d58509485564e24d5d9f6aac9ee9ebc0c37) 的 utils3d_moge 包和 LICENSE。
- 在项目根目录执行 py -3.12 pcvr/prepare_moge.py <moge3目录>，将两个稀疏模块改为使用本地 moge_sparse.py。该文件与 moge_worker.py 一同放在 depth 下。
- 将环境变量 JHVR_TEST_MOGE 指向包含 moge_worker.py 的 depth 目录，运行 flutter test test/vr_depth_test.dart。去掉该变量测试 DA3。

- vitg.pt 使用 [微软 MoGe-3 ViT-G](https://huggingface.co/microsoft/moge-3-vitg/tree/338f3b634fe6f67af2481d74e923542ff994c57d) 下的 model.pt，保留 ViT-L 的 model.pt。权重许可 CC BY-NC-SA 4.0。ViT-G 文件 SHA256 为 ce7c15417e9105c2ace7b4272e2cc69e36940921211eb7fa05d4d0bb03f0a00c。
- 设置 JHVR_TEST_G=1 并指定 JHVR_TEST_MOGE 运行 ViT-G 集成测试。
