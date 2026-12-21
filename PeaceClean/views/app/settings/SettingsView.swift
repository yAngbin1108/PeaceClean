import SwiftUI


enum logsdisplaymode: String, CaseIterable {
    case tabs = "单独标签页"
    case toolbar = "工具栏"
    case content = "主页面"
}

struct SettingsView: View {
    @EnvironmentObject private var mgr: pcmanager
    @AppStorage("logsdisplaymode") private var selectedLogDisplayMode: logsdisplaymode = .toolbar
    @AppStorage("loggerNoBS") private var loggerNoBS = true

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("内核读写", value: mgr.dsready ? "已就绪" : "未就绪")
                    LabeledContent("远程调用", value: mgr.rcready ? "已就绪" : "未就绪")
                    LabeledContent("游戏内弹窗", value: mgr.popupRunning ? "运行中" : "已停止")
                } header: {
                    HeaderLabel(text: "运行状态", icon: "scope")
                }

                Section {
                    Toggle("简洁日志", isOn: $loggerNoBS)
                    Picker("日志显示位置", selection: $selectedLogDisplayMode) {
                        ForEach(logsdisplaymode.allCases, id: \.self) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.menu)
                } header: {
                    HeaderLabel(text: "应用", icon: "gearshape")
                }

                Section {
                    Text("PeaceClean 设备清理工具")
                    Text("设备清理、游戏内弹窗、内核读写与远程调用。")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                } header: {
                    HeaderLabel(text: "关于", icon: "info.circle")
                }
            }
            .navigationTitle("设置")
        }
    }
}
