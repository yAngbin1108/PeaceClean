import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var mgr: pcmanager
    @ObservedObject private var logger = globallogger
    @AppStorage("logsdisplaymode") private var selectedlogsdisplaymode: logsdisplaymode = .toolbar
    @AppStorage("loggerNoBS") private var loggernobs: Bool = true
    @State private var showSettings = false
    @State private var downloadingKernel = false

    var body: some View {
        NavigationStack {
            List {
                if !mgr.hasOffsets {
                    PlainAlert(title: "未找到偏移量", icon: "exclamationmark.triangle.fill", text: "先运行漏洞利用，或获取内核缓存。")
                }
                kernelSection
                remoteCallSection
                cleanSection
                popupSection
                if weonadebugbuild_pjbweouttahereexclamationmark && mgr.dsready {
                    debugSection
                }
                if selectedlogsdisplaymode == .content {
                    logsSection
                }
            }
            .navigationTitle("PeaceClean")
            .toolbar {
                if selectedlogsdisplaymode == .toolbar {
                    Button { mgr.showLogs.toggle() } label: { Image(systemName: "terminal") }
                }
                Button { showSettings.toggle() } label: { Image(systemName: "gear") }
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
        }
    }

    private var kernelSection: some View {
        Section {
            LabeledContent {
                statusIcon(ready: mgr.dsready, running: mgr.dsrunning, failed: mgr.dsattempted && mgr.dsfailed)
            } label: {
                Button("运行漏洞利用") {
                    offsets_init()
                    mgr.run()
                }
                .disabled(mgr.dsready || mgr.dsrunning || isdebugged())
            }
            if !mgr.hasOffsets {
                Button {
                    guard !downloadingKernel else { return }
                    downloadingKernel = true
                    DispatchQueue.global(qos: .userInitiated).async {
                        let ok = fetchkcache() && dlkcache()
                        DispatchQueue.main.async {
                            mgr.hasOffsets = ok
                            downloadingKernel = false
                        }
                    }
                } label: {
                    if downloadingKernel {
                        Label("正在获取内核缓存...", systemImage: "arrow.down.circle")
                    } else {
                        Label("获取内核缓存", systemImage: "arrow.down.circle")
                    }
                }
                .disabled(downloadingKernel || !mgr.dsready)
            } else {
                LabeledContent {
                    if mgr.vfsready && mgr.sbxready {
                        Image(systemName: "checkmark.circle")
                    } else if mgr.vfsrunning || mgr.sbxrunning {
                        ProgressView()
                    }
                } label: {
                    Button("初始化系统") {
                        mgr.vfsinit()
                        mgr.sbxescape()
                    }
                    .disabled(!mgr.dsready || mgr.vfsrunning || mgr.sbxrunning || (mgr.vfsready && mgr.sbxready))
                }
            }
        } header: {
            HeaderLabel(text: "内核读写", icon: "externaldrive")
        }
    }

    private var remoteCallSection: some View {
        Section {
            LabeledContent {
                statusIcon(ready: mgr.rcready, running: mgr.rcrunning, failed: mgr.rcfailed)
            } label: {
                Button("初始化远程调用") {
                    mgr.rcinit(process: "SpringBoard", migbypass: false) { success in
                        mgr.logmsg(success ? "远程调用初始化成功" : "远程调用初始化失败")
                        if !success { mgr.rcfailed = true }
                    }
                }
                .disabled(!mgr.dsready || mgr.rcrunning || mgr.rcready || isdebugged())
            }
            if mgr.rcready {
                Button("销毁远程调用", role: .destructive) { mgr.rcdestroy() }
            }
        } header: {
            HeaderLabel(text: "远程调用", icon: "syringe")
        } footer: {
            Text("游戏内弹窗需要先完成内核读写和 SpringBoard 远程调用初始化。")
                .font(.footnote)
        }
    }

    private var cleanSection: some View {
        Section {
            Button("清理 Keychain") { mgr.runClean(index: 0) }
            Button("清理和平精英黑设备") { mgr.runClean(index: 1) }
            Button("清理系统残留") { mgr.runClean(index: 2) }
            Button("变更设备标识符") { mgr.runClean(index: 3) }
            Button("深度清理 Keychain 残留") { mgr.runClean(index: 4) }
            Button(role: .destructive) { mgr.runClean(index: 5) } label: { Text("一键新机（清理并重启）") }
            Divider()
            LabeledContent("游戏进程会话") {
                Text(mgr.gameSessionReady ? "已连接" : (mgr.gameConnecting ? "连接中…请切到游戏" : "未连接"))
            }
            Button(mgr.gameSessionReady ? "断开游戏进程会话" : (mgr.gameConnecting ? "取消连接" : "连接游戏进程 (ShadowTrackerExtra)")) {
                (mgr.gameSessionReady || mgr.gameConnecting) ? mgr.endGameSession() : mgr.startGameSession()
            }
            .disabled(!mgr.dsready)
            Button("游戏 Keychain 清理") { mgr.runGameClean(index: 0) }
                .disabled(!mgr.gameSessionReady || mgr.gameCleanRunning)
            Button("游戏标识符读取") { mgr.runGameClean(index: 1) }
                .disabled(!mgr.gameSessionReady || mgr.gameCleanRunning)
            Button("游戏残留读取") { mgr.runGameClean(index: 2) }
                .disabled(!mgr.gameSessionReady || mgr.gameCleanRunning)
            Button("游戏清理全部") { mgr.runGameClean(index: 3) }
                .disabled(!mgr.gameSessionReady || mgr.gameCleanRunning)
            Button("游戏残留清理（免注入·不会 attach 游戏进程）") { mgr.runContainerResidueClean() }
                .disabled(mgr.gameCleanRunning)
            Button(mgr.ballRunning ? "游戏内悬浮球：已注入" : "注入游戏内悬浮球 (PeaceCleanBall)") { mgr.requestGameBall() }
                .disabled(!mgr.dsready)
        } header: {
            HeaderLabel(text: "设备清理", icon: "trash")
        } footer: {
            Text("清理功能在 PeaceClean 应用内执行，请按需选择。")
                .font(.footnote)
        }
    }

    private var popupSection: some View {
        Section {
            Button {
                mgr.popupRunning ? mgr.stopPopup() : mgr.startPopup()
            } label: {
                Label(mgr.popupRunning ? "关闭游戏内弹窗" : "在游戏内显示弹窗", systemImage: mgr.popupRunning ? "xmark.circle" : "rectangle.on.rectangle")
            }
            .disabled(!mgr.dsready || !mgr.rcready)
        } header: {
            HeaderLabel(text: "游戏内弹窗", icon: "rectangle.on.rectangle")
        } footer: {
            Text("注入 SpringBoard 的浮层弹窗，显示在游戏画面上方。")
                .font(.footnote)
        }
    }

    private var debugSection: some View {
        Section(header: HeaderLabel(text: "调试信息", icon: "ant")) {
            LabeledContent("内核基址") { Text(String(format: "0x%llx", mgr.kernbase)).font(.system(.body, design: .monospaced)) }
            LabeledContent("内核滑动值") { Text(String(format: "0x%llx", mgr.kernslide)).font(.system(.body, design: .monospaced)) }
        }
    }

    private var logsSection: some View {
        Section(header: HeaderLabel(text: "日志", icon: "terminal")) {
            let combined = logger.logs.joined(separator: "\n")
            Text(loggernobs ? combined : logger.logs.joined(separator: "\n"))
                .font(.system(size: 13, design: .monospaced))
                .textSelection(.enabled)
            Button("复制全部日志") { UIPasteboard.general.string = combined }
            Button("清除日志", role: .destructive) { logger.clear() }
        }
    }

    @ViewBuilder
    private func statusIcon(ready: Bool, running: Bool, failed: Bool) -> some View {
        if ready { Image(systemName: "checkmark.circle").foregroundColor(.green) }
        else if running { ProgressView() }
        else if failed { Image(systemName: "xmark.circle").foregroundColor(.red) }
    }
}
