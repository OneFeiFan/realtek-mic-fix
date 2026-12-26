# 参与开发

[English](CONTRIBUTING.md) · [使用说明](README.zh-CN.md) · [技术说明](docs/how-it-works.zh-CN.md)

## 反馈问题

[提交问题](https://github.com/OneFeiFan/realtek-mic-fix/issues)时请写明电脑型号、Windows 和音频驱动版本、运行的入口文件名及窗口原文。如果检测出错，可以附上每轮四个声道的统计数值。请隐去账号、本机路径和设备实例标识，不要上传录音、校准文件、驱动或备份。

申请适配新机型时，请说明原始输入格式和各声道在安静、说话时的表现。仅凭声卡芯片相同，无法判断新设备能否使用同一套映射。

## 运行离线测试

在 64 位 Windows 上，从仓库根目录用 Windows PowerShell 5.1 执行以下命令。两组测试均不会开启麦克风、申请提权、改动系统文件或重启服务。

```powershell
powershell.exe -NoProfile -File .\tests\Test-AdaptiveMapping.ps1
powershell.exe -NoProfile -File .\tests\Test-VoiceDetection.ps1
```

每条命令结束时应显示 `PASS`，退出码为 0。映射测试使用临时生成的模拟配置，并模拟设备检查和音频服务操作。人声检测测试直接向分析程序输入合成信号。

| 文件 | 负责的工作 |
| --- | --- |
| [VoiceProbe.cs](files/VoiceProbe.cs) | 通过 WASAPI 采集声音，逐帧计算特征并选择声道 |
| [ChannelMap.ps1](files/ChannelMap.ps1) | 解析配置，限定修改范围，逐字节校验 |
| [MicFix.ps1](files/MicFix.ps1) | 检查设备、提示用户、备份文件、申请管理员权限及恢复音频服务 |
| [en.psd1](files/en.psd1) 和 [zh.psd1](files/zh.psd1) | 中英文界面文案，修改时请保持键名和格式占位符一致 |

双击入口时，中文 Windows 界面显示中文提示，其余显示英文。要在适配的电脑上核对特定语言，可以执行以下只读命令。

```powershell
powershell.exe -NoProfile -File .\files\MicFix.ps1 -Action Check -Language en
powershell.exe -NoProfile -File .\files\MicFix.ps1 -Action Check -Language zh
```

Windows PowerShell 源码请保存为带 BOM 的 UTF-8。改动配置解析或声道检测逻辑时，请补充合成样本测试。提交拉取请求时，请分别列出离线结果、实机结果和未验证部分。
