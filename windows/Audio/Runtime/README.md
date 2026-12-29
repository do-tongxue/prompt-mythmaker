# Windows x64 听写原生库

这四个 DLL 与 Whisper.net 1.9.6 使用同一份原生源码。上游 CMake 项目提供 Whisper 和 GGML 目标名称，项目在发布时把 DLL 随 .NET 程序放入 **runtimes/noavx/win-x64**。[Whisper.net 构建源码](https://github.com/sandrohanea/whisper.net/tree/eb7fdccbe5cfd3ad2102f7360aed8621c0ea4902) · [固定的 whisper.cpp 提交](https://github.com/ggml-org/whisper.cpp/tree/96ec4d9823e9d0211944172da35f9f29134af990)

使用 CMake 4.2.3 和 llvm-mingw 20261215 UCRT 的 **x86_64-w64-mingw32-clang** 与 **clang++** 从上游 CMake 根目录构建。目标系统为 Windows，处理器为 x86_64，构建类型为 Release。启用 **BUILD_SHARED_LIBS**，设置 **CMAKE_SHARED_LINKER_FLAGS=-static**。关闭 **GGML_NATIVE**、**GGML_OPENMP**、**GGML_LLAMAFILE**、**GGML_AVX**、**GGML_AVX2**、**GGML_BMI2**、**GGML_FMA**、**GGML_F16C** 以及 Whisper 的测试、示例和服务器。给 whisper、ggml、ggml-base 和 ggml-cpu 目标设置空的 **PREFIX**，使用 Windows DLL 文件名。[llvm-mingw 发布](https://github.com/mstorsjo/llvm-mingw/releases/tag/20261215)

交叉编译后用 **llvm-objdump -p** 检查四个 DLL 的导入。允许的依赖是 Windows 自带的系统库及同目录的 GGML DLL。发布包附带静态链接组件的许可证。
