import Foundation

/// CarDash constants — mirrors the firmware protocol v1 contract.
enum Config {
    static let appVersion = "1.0"

    // Nordic UART Service (same UUIDs the firmware registers)
    static let nusService = "6e400001-b5a3-f393-e0a9-e50e24dcca9e"
    static let nusRX      = "6e400002-b5a3-f393-e0a9-e50e24dcca9e" // phone writes
    static let nusTX      = "6e400003-b5a3-f393-e0a9-e50e24dcca9e" // board notifies

    static let deviceName = "CarDash"

    // Map style order shown in Settings (index == firmware style number)
    static let styleNames = [
        "原版", "罪恶都市", "GTA5", "赛博朋克", "复古纸地图", "极简黑白",
        "蓝图", "掌机像素", "雷达", "寻宝罗盘", "卫星图", "龙珠雷达"
    ]
    static let styleDescs = [
        "高德默认底图，16 色传输", "浅色街区深色道路", "深色地面紫色路线",
        "深色地面青色道路", "米黄纸色白天清晰", "独立黑白道路网",
        "深蓝底网格", "掌机 4 色绿屏", "墨绿单色扫描线", "六边形罗盘",
        "高德卫星照片", "绿色雷达不下载底图"
    ]

    // UserDefaults keys
    static let kAmapKey   = "amap_key"
    static let kStyle     = "map_style"
    static let kRoadInfo  = "road_info"
    static let kBrightAuto = "bright_auto"
    static let kBrightness = "brightness"
}
