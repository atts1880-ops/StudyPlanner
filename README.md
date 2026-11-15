# 学程

《面向大学生的个人学习与日程规划 Agent》第一阶段的 HarmonyOS 手机工程。应用以北京时间规划一周内的学习任务，并在设备本地保存数据。

## 真机运行

1. 用 DevEco Studio 打开本 `StudyPlanner` 目录并同步工程。项目的最低兼容版本是 HarmonyOS 5.0.0（API 12），编译使用 IDE 自带的 HarmonyOS SDK。[工程配置说明](https://developer.huawei.com/consumer/en/doc/harmonyos-guides/ide-hvigor-build-profile-app/)
2. 在支持目标 API 的手机上开启开发者模式和 USB 调试，连接电脑并确认调试授权。在 IDE 中选择该手机。
3. 打开 **Project Structure → Signing Configs**，为 HarmonyOS 应用生成调试签名，按 IDE 提示登录。选择 `entry` 并点击 **Run**，由 IDE 构建和安装调试包。[官方真机运行流程](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/start-with-ets-stage/)
4. 启动后在「数据录入」依次录入课程、待办和可学习时间。日期格式为 `YYYY-MM-DD`，时间格式为 `HH:mm`。在「周计划」选对应周，生成预览，确认保存，再退出并重开应用检查结果。

此环境未检测到 DevEco Studio、HarmonyOS SDK 和可用真机连接。项目尚未经过 Hvigor 构建、签名安装和真机界面检查。实际课表也尚未录入。

## 本机业务验证

在 Node.js 24 中，从工程根目录运行以下命令。无需安装 npm 依赖。

```powershell
node --test tests/study-planner.test.mjs
```

测试直接执行工程中的排程、校验和数据访问代码。数据库测试用桌面 SQLite 代替 ArkData，验证 SQL 和事务行为。应用启动、界面操作和设备重启后的持久化仍需在鸿蒙真机上验证。

课程设计用例图、排程活动图和实际操作步骤见[阶段验收记录](docs/阶段验收.md)。
