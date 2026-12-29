# （土豆姐版）提示词翻译器

把口述或打字输入的需求改写成可以直接发给 AI 的提示词。工具只改写文字，不会执行提示词里的任务。

## 下载桌面版 · 0.5.0

| 选择你的电脑 | 直接下载 | 下载后怎么打开 |
| --- | --- | --- |
| **Windows 11** · x64 | **[下载 Windows 语音修复版](https://github.com/do-tongxue/prompt-mythmaker/releases/download/v0.5.0/PromptMythmaker-0.5.0-win-x64-voice-fix.zip)** · 119.3 MB | 右键点击 ZIP →「全部解压」→ 双击 `PixelPotato.exe` |
| **Mac** · Apple 芯片，macOS 13 或更新版本 | **[下载 Mac 版](https://github.com/do-tongxue/prompt-mythmaker/releases/download/v0.5.0/PromptMythmaker-0.5.0-mac-arm64.zip)** · 3.4 MB | 双击 ZIP 解压 → 打开「（土豆姐版）提示词翻译器.app」 |

**从旧版 Windows 更新**　退出旧版，把 `voice-fix.zip` 结尾的压缩包完整解压到新文件夹，保留 `models` 和 `runtimes`，再运行新版 `PixelPotato.exe`。修复版已自带听写所需的原生库。

**不确定选哪个？**

- **Windows**　任务栏有四格窗口形的「开始」按钮。按 **Win + I**，在「系统 → 系统信息」中找到「系统类型」，确认处理器为 x64。
- **Mac**　屏幕左上角有苹果标志。点「关于本机」，如果「芯片」写着 Apple M 系列，就选 Mac 版。此包不支持 Intel Mac。

只需下载对应的一份 ZIP。[发布页](https://github.com/do-tongxue/prompt-mythmaker/releases/tag/v0.5.0) 中的 Source code 和绿色 Code 菜单里的 Download ZIP 都是源码。Windows 包含离线听写模型和运行库，请保留整个解压文件夹。Windows 版未签名，Mac 版使用本机临时签名，未经 Apple 公证。

**不想安装或使用其他设备？** 复制 [改写器](（土豆姐版）提示词翻译器-复现包/01-改写器.md) 全文发给一个新的 AI 对话，等它回复后再发送原话。更多示例见 [复现包](（土豆姐版）提示词翻译器-复现包/)。

## 第一次使用

输入「这个程序有点卡，帮我找找原因」，按回车或点圆脸土豆。检查改写结果，点复制图标，再粘贴到你用的 AI 对话。按 Shift + Enter 换行，按 Esc 取消。

| 操作 | Windows | Mac |
| --- | --- | --- |
| 复制提示词 | Ctrl + Shift + C | ⇧⌘C |
| 找回原句 | Ctrl + Shift + E | ⇧⌘E |
| 开始或结束听写 | Ctrl + Shift + D | ⇧⌘D |
| 查看参考 | Ctrl + R | ⌘R |
| 切换置顶 | Ctrl + Shift + P | ⇧⌘P |
| 清空输入 | Ctrl + N | ⌘N |

**普通话听写**　点声波图标开始，再点一次停止。Windows 需允许桌面应用使用麦克风，每段最多五分钟。Mac 需允许麦克风和语音识别权限，也可以直接在输入框使用系统听写。

## 两种改写方式

**本机改写** 是启动时的默认模式。它根据动作、对象和上下文匹配任务，再按目标和限制选择做法。任务明确但缺几个关键条件时，可以把确认或提问写成提示词。问候、没有实质改进空间或超出本机覆盖的输入会原样返回。

**改写规则** 适用于本机、联网和联网失败后的本机回退。适用的原则优先。通用任务可以按 pstack 的思路补清目标、交付结果与验收方式。只调整了礼貌用语或标点的候选结果会退回原句。原样返回的结果可直接复制。点「编辑原句」可以找回本次口述。

**Codex 联网** 更适合长口述。可在「改写方式」中切换。使用已登录的本机 Codex 命令行，按下改写会发送文字、改写说明和方法摘要给 Codex，使用相应账号额度。不需要在应用中填写密钥。联网报错或超时时会自动使用本机规则。退出后重新打开恢复离线模式。

两种方式共用一套匹配规则。先区分回复、写作、汇报、计划、排查、性能、媒体剪辑与变速、界面和资料分析，再看原话缺的是目标、做法还是验收。引号里的素材保留原文。明确的限制、数值和最后一次改口优先。只在原则确实改变了提示词时引用。

开放的提速需求可提出 100 倍挑战并要求实测，开放的闪退排查可推进到防止同类故障复发。回复缺少目的时，可让 AI 先复述理解再起草。汇报或计划缺少关键信息时，可让 AI 逐个问清再组织内容。具体的小改动直接改写。多项指令会尽量逐项保留。

内置听写只使用设备端中文识别，应用不保存录音或建立历史记录。请在点击录音前确认环境合适。

## 引用与素材

内置 13 条方法，参考 [poteto.fyi 非官方整理](https://poteto.fyi/prompts/) 和 [pstack](https://github.com/lgs/lauren-plugins/tree/main/pstack)。应用保留英文摘录，中文说明是本工具对方法的应用解读。这里使用规则和提示词引导，没有训练新模型。工具与原作者无隶属关系。

[圆脸土豆](Avatar.png) 是用内置 imagegen 生成的手绘风格吉祥物，用于窗口按钮和应用图标。[生成说明及提示词](头像生成说明.md) 和源代码随附。

## Mac 源码构建和检查

在此目录执行 `bash build.sh` 会编译 Swift 源码、生成图标、签名并替换本目录的应用包。需安装 Xcode Command Line Tools。源码面向 Apple Silicon 和 macOS 13 及以上。Codex 联网模式使用 `/opt/homebrew/bin/codex`。

```sh
xcrun swiftc Translation.swift OfflineTranslator.swift Tests/TranslationTests.swift -o "$TMPDIR/potato-check"
"$TMPDIR/potato-check"
codesign --verify --deep --strict （土豆姐版）提示词翻译器.app
```

`Tests/LiveTest.swift` 为独立联网测试，显式运行时会提交一条自编例句。

## 支持项目

如果这个工具帮你省了时间，欢迎用微信扫码请我喝杯咖啡。支持完全自愿。

<img src="assets/wechat-pay.jpg" alt="微信支付收款码，收款人 do同学" width="320">
