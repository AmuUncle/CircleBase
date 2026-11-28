# CarDash iOS App

独立 SwiftUI 工程（iOS 16+），不依赖参考项目代码。蓝牙配对体验与参考项目一致，协议为 CarDash v1。

## 打开与编译

1. 用 Xcode 16 打开 `CarDash.xcodeproj`
2. 选择你的开发团队（Signing）与目标设备
3. 直接在真机运行（后台定位与蓝牙需要真机，模拟器不支持 BLE 外设通信）

工程文件由 `gen_pbxproj.py` 生成。若新增/删除 `.swift` 文件，编辑脚本顶部的 `SWIFTS` 列表后运行：

```bash
python gen_pbxproj.py
```

## 首次使用

1. 打开 App →「设置」→ 输入高德 Key（Web 服务 Key，用于逆地理编码与路况）
2. 回到「巡航」页 → 点「扫描圆屏」→ 选择名为 `CarDash` 的设备
3. 圆屏会显示 6 位配对码；系统弹出配对框时输入该码
4. 连上后自动：校时、推风格、推 GPS/速度/朝向、取道路名与路况

## 隐私与权限

- `Info.plist` 已声明后台定位（`location`）与蓝牙（`bluetooth-central`）权限
- `NSLocationAlwaysAndWhenInUseUsageDescription` 与 `NSBluetoothAlwaysUsageDescription` 已配置
- 锁屏持续定位会明显增加耗电，这是巡航场景的必要代价

## 模块结构

| 文件 | 职责 |
|---|---|
| `Core/BleLink.swift` | CoreBluetooth 扫描/连接/配对、NUS 读写、写队列、状态补发 |
| `Core/LocationService.swift` | 后台 GPS、速度、`course` 朝向、静止保持、WGS-84→GCJ-02 |
| `Core/AmapService.swift` | 高德 REST：道路名（regeo）、路况（traffic rectangle） |
| `Core/MapImageSource.swift` | 高德静态地图取图（`v3/staticmap`），解码为 RGBA 像素；协议化，可换 SDK 截图 |
| `Core/RasterEncoder.swift` | 材质分类 / 道路 mask / 16 色量化 → RLE+hex → G/P/D 帧 |
| `Core/MapFeeder.swift` | 12 风格调度：栅格取图推送 + 龙珠矢量轨迹 |
| `Core/CruiseController.swift` | 编排：定位→协议→BLE，10 分钟校时 |
| `Core/Geo.swift` | 坐标系转换、方位角 |
| `Views/*` | 连接页、巡航主页、设置页 |

## 地图风格（12 种，已接入）

设置页可切换 12 种风格，切换后自动清空板子旧帧并重新取图：

| 类别 | 风格 | 取图管线 |
|---|---|---|
| 索引 16 色 | 原版(0)、卫星图(10) | 静态地图 → 频次量化 → 包内调色板 |
| 材质分类栅格 | 罪恶都市/GTA5/赛博朋克/复古纸(1-4)、蓝图/像素/雷达/罗盘(6-9) | 静态地图 → HSV 材质分类（0 街区/1 道路/2 绿地/3 水）→ 板子按风格换色 + 叠特效 |
| 道路 mask | 极简黑白(5) | 静态地图 → 白/橙道路二值化 |
| 纯矢量 | 龙珠雷达(11) | 不取图，仅 GPS 轨迹 → 板子本地绿色方格网 |

取图用高德**静态地图 Web 服务**（`v3/staticmap`，最大 1024²，支持卫星/路况，复用你填的 Web 服务 Key）。栅格 160×160、约 220 m 移动重取一次，RLE+hex 分包经 NUS 写入。

## 已知边界

- 限速/电子眼：高德 REST 无公开接口；`AmapService.fetchCruiseFacilities` 预留导航 SDK 桥接位，默认返回 0（板子不显示限速牌/电子眼）。
- 静态地图会保留 POI 标注文字（无法像地图 SDK 截图那样关闭），材质分类把文字当"街区"处理，视觉上可接受。`MapImageSource` 是协议，后续可换 SDK 截图实现而不用改编码器。
- 未做代码签名配置（用户自行处理）。
