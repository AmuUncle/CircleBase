import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var cruise: CruiseController
    @AppStorage(Config.kAmapKey) private var amapKey = ""
    @ObservedObject private var ble = BleLink.shared
    @State private var keyDraft = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("高德 API") {
                    SecureField("输入高德 Key", text: $keyDraft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("保存 Key") {
                        amapKey = keyDraft.trimmingCharacters(in: .whitespaces)
                    }
                    Text(amapKey.isEmpty ? "未配置：道路名与路况不可用" : "已配置：道路名与路况可用")
                        .font(.caption).foregroundColor(amapKey.isEmpty ? .orange : .green)
                }

                Section("地图风格（圆屏）") {
                    Picker("风格", selection: $cruise.style) {
                        ForEach(0..<Config.styleNames.count, id: \.self) { i in
                            Text(Config.styleNames[i]).tag(i)
                        }
                    }
                    Text(Config.styleDescs[cruise.style])
                        .font(.caption).foregroundColor(.secondary)
                }

                Section("巡航数据") {
                    Toggle("道路信息（限速/路况）", isOn: $cruise.roadInfoEnabled)
                    Text("限速与电子眼需接入高德导航 SDK；道路名与路况走 REST。")
                        .font(.caption).foregroundColor(.secondary)
                }

                Section("连接") {
                    HStack {
                        Text("状态")
                        Spacer()
                        Text(ble.status).foregroundColor(.secondary)
                    }
                    Button(ble.isReady ? "断开圆屏" : "扫描圆屏") {
                        if ble.isReady { ble.disconnect() } else { ble.startScan() }
                    }
                }

                Section("关于") {
                    HStack { Text("版本"); Spacer(); Text(Config.appVersion).foregroundColor(.secondary) }
                    Text("个人使用。蓝牙配对与圆屏显示见设计文档。")
                        .font(.caption).foregroundColor(.secondary)
                }
            }
            .navigationTitle("设置")
            .onAppear { keyDraft = amapKey }
        }
    }
}
