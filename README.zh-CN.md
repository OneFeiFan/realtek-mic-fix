# Realtek 内置麦克风声道修复工具

**[English](README.md)** · [下载 Windows 压缩包](https://github.com/OneFeiFan/realtek-mic-fix/releases/latest/download/realtek-mic-fix-windows.zip) · [技术说明](docs/how-it-works.zh-CN.md)

如果你的 **华硕 ROG 幻 15（GA503RM）** 在浏览器里能正常收音，Discord 桌面版却只有杂音或完全无声，先双击 **`Check.cmd`**。这一步只读设备信息和声道表，不会开启麦克风。

在实测的这台电脑上，人声集中在第 3、4 路。应用直接取原始输入的前两路时，收到的几乎全是底噪。工具会测量四路输入，找出说话时有效的两路，再按需更新本机的 Fortemedia 声道映射。

**目前只在一台搭载 Realtek ALC285 和 Fortemedia 的 GA503RM 上实测过，系统为 64 位 Windows 11。** 相同的声卡芯片也可能采用不同的接线。设备或文件格式检查未通过时，请保留原配置。本项目由社区独立开发。

## 先判断是否需要修复

1. [下载发布包](https://github.com/OneFeiFan/realtek-mic-fix/releases/latest/download/realtek-mic-fix-windows.zip)，完整解压到本机可写目录。请保留启动脚本旁的 `files` 文件夹。工具使用系统自带的 64 位 Windows PowerShell 5.1，在本机编译 C# 检测程序。
2. 双击 **`Check.cmd`**，确认窗口显示 Realtek ALC285、四声道 48 kHz 输入和 Fortemedia。`28/28` 表示全部配置都启用了映射，实际人声位置还要靠下一步判断。
3. 结束通话，暂停音乐和视频。双击 **`Detect.cmd`**，准备好后按回车。先安静 3 秒，再用正常音量连续说话 5 秒，重复一轮。窗口会显示两轮结果和需要修改的组数。声音只在内存中处理，不保存、不上传。

| 窗口显示的结果 | 接下来怎么做 |
| --- | --- |
| 28 组映射都与实测一致 | 保留配置，检查下方的 Windows 和 Discord 设置。 |
| 两轮指向同一对声道，部分配置需要修改 | 如果仍然无声或只有杂音，运行 `Repair.cmd`。 |
| 找不到唯一的两路人声，或两轮结果不一致 | 避开旁人说话和扬声器声音，降低背景噪声后重新检测。工具不会猜测声道。 |
| 设备、格式或配置结构不兼容 | 保留原文件，查看[适用条件](docs/how-it-works.zh-CN.md)。 |

## 修复后听一句完整的回放

**保存配置时系统声音会短暂中断。** 先等驱动更新完成，按系统提示重启，再退出语音软件。双击 **`Repair.cmd`**，按提示重新做两轮检测。以后驱动更新后如果故障复现，可以直接运行这个入口，每次都会重新测量。

需要修改时，按 Windows 提示确认管理员权限。脚本会把当前校准文件备份到 `Backups`，校验并替换文件，然后重启音频服务。请把备份和工具一起保留，以便[恢复](docs/how-it-works.zh-CN.md#恢复原配置)。

在 Windows 的内置麦克风设置里，把音频增强设为**设备默认效果**。在 Discord 选择 Realtek 内置输入，使用**自定义 + Krisp**，关闭**绕过系统音频输入处理**。重新打开 Discord，用「麦克风调试」说一句完整的话。回放里能听清整句才算恢复，底噪也可能让输入条跳动。

**需要撤销时**，退出语音软件，双击 **`Undo.cmd`**，输入大写 `YES`。脚本只会还原与当前文件匹配且校验通过的备份。下载包不含原厂校准文件、驱动程序或录音。

## 项目资料

[工作原理和验证范围](docs/how-it-works.zh-CN.md) · [参与开发和离线测试](CONTRIBUTING.zh-CN.md) · [反馈问题](https://github.com/OneFeiFan/realtek-mic-fix/issues) · [MIT 许可](LICENSE)
