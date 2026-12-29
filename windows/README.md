# （土豆姐版）提示词翻译器 · Windows

以 [GitHub 上的 Mac 0.5.0](https://github.com/do-tongxue/prompt-mythmaker/tree/d737f97) 为基准。面向 Windows 11 x64。

## 打开使用

完整解压 Windows ZIP，双击里面的 **PixelPotato.exe**。ZIP 自带 .NET 运行时和普通话听写模型。首次启动默认使用本机规则，打字改写无需登录或联网，也没有模型 token 费用。

- 输入或粘贴原句，按 Enter 或点圆脸土豆改写。Shift+Enter 换行。按 Esc 取消进行中的操作。
- 用「编辑原句」找回输入。改写结果需要澄清时，用「补充原句」继续编辑。
- 用「参考」查看实际用到的方法、相关片段和来源。复制操作取提示词正文。
- 麦克风按钮开始或停止普通话听写，每段最多五分钟。语音在设备上识别，音频只在处理期间留在内存。需要在 Windows 设置中允许桌面应用访问麦克风。
- 听写修复版自带 Windows x64 原生识别库，无需另装 Visual C++ Redistributable。使用时请完整解压，保留 models 和 runtimes 文件夹。
- 在「改写方式」中可以选择「Codex 联网」。需先在 PowerShell 安装并登录 [官方 Codex CLI](https://learn.chatgpt.com/docs/codex/cli)。联网改写会发送输入文字、规则和方法摘要并使用该账号额度。超时或失败会回到本机规则。下次启动默认使用本机改写。

| 快捷键 | 操作 |
| --- | --- |
| Ctrl+N | 清空 |
| Ctrl+Shift+E | 找回原句 |
| Ctrl+Shift+C | 复制提示词 |
| Ctrl+R | 查看参考 |
| Ctrl+Shift+P | 切换置顶 |
| Ctrl+Shift+D | 开始或结束听写 |

应用不建立提示词或录音历史。分发包未做 Windows 代码签名。

## 从源码构建

在 Windows 11 x64 安装 [.NET 10 SDK](https://dotnet.microsoft.com/download/dotnet/10.0) 后，从仓库根目录用 PowerShell 执行以下命令。

~~~powershell
.\windows\build.ps1
~~~

构建脚本会执行和 Mac 0.5.2 的对照测试，发布到 **windows/dist/PromptMythmaker-0.5.2-win-x64.zip**。脚本会下载并校验听写模型。如果已有该文件，可以传入 **-ModelPath**。

可单独执行 **dotnet run --project windows/Tests -c Release**。测试夹具来自 GitHub Mac 版提交 d737f97，包含标题、正文、处理方式和引用。在 Windows 电脑上启动时，可检查中文输入法、剪贴板、窗口置顶和缩放、断网录音、已登录的 Codex 调用和超时回退。
