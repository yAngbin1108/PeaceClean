import SwiftUI
import UniformTypeIdentifiers

enum taboptions {
    case applying, logs
}

let g_isunsupported: Bool = isunsupported()
var weonadebugbuild_pjbweouttahereexclamationmark: Bool = false

@main
struct PeaceClean: App {
    @StateObject private var mgr = pcmanager.shared
    @Environment(\.scenePhase) private var scenephase
    @AppStorage("logsdisplaymode") private var logsdisplaymode: logsdisplaymode = .toolbar
    @State private var selectedtab: taboptions = .applying

    init() {
        #if DEBUG
        weonadebugbuild_pjbweouttahereexclamationmark = true
        #endif
        let fixMethod = class_getInstanceMethod(UIDocumentPickerViewController.self, #selector(UIDocumentPickerViewController.fix_init(forOpeningContentTypes:asCopy:)))!
        let origMethod = class_getInstanceMethod(UIDocumentPickerViewController.self, #selector(UIDocumentPickerViewController.init(forOpeningContentTypes:asCopy:)))!
        method_exchangeImplementations(origMethod, fixMethod)
        globallogger.capture()
    }

    var body: some Scene {
        WindowGroup {
            TabView(selection: $selectedtab) {
                ContentView()
                    .tabItem { Image(systemName: "scope") }
                    .tag(taboptions.applying)
                if logsdisplaymode == .tabs {
                    LogsView(logger: globallogger)
                        .tabItem { Image(systemName: "terminal") }
                        .tag(taboptions.logs)
                }
            }
            .environmentObject(mgr)
            .overlay {
                if mgr.showrespring {
                    respringview().brightness(-1.0).ignoresSafeArea()
                }
            }
            .sheet(isPresented: Binding(
                get: { logsdisplaymode == .toolbar && mgr.showLogs },
                set: { mgr.showLogs = $0 }
            )) {
                LogsView(logger: globallogger)
            }
            .onAppear {
                if !isunsupported() {
                    init_offsets()
                    offsets_init()
                    mgr.hasOffsets = emergencyfixfunctiontobereplacedlateronquestionmark()
                } else {
                    Alertinator.shared.alert(
                        title: "设备不受支持",
                        body: "当前系统或设备不在支持范围内。",
                        actionLabel: "退出",
                        action: { exitinator() }
                    )
                }
            }
            .onChange(of: scenephase, perform: handleScenePhase)
        }
    }

    private func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .inactive, .background:
            // 切到游戏时 PeaceClean 留在后台（静音音频保活）：远程会话和悬浮球都要保留。
            // 真正关闭（划掉 App）后，dylib 的心跳看门狗会在 4 秒内自动移除悬浮球。
            globallogger.stopcapture()
        case .active:
            globallogger.capture()
        @unknown default:
            break
        }
    }
}

extension UIDocumentPickerViewController {
    @objc func fix_init(forOpeningContentTypes contentTypes: [UTType], asCopy: Bool) -> UIDocumentPickerViewController {
        fix_init(forOpeningContentTypes: contentTypes, asCopy: true)
    }
}

extension String: @retroactive Error {}
