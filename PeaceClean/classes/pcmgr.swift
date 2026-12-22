//
//  pcmanager.swift
//  lara
//
//  Created by ruter on 23.03.26.
//

import Combine
import Foundation
import Darwin
import notify
import UIKit
import WebKit

private func loadMutablePropertyListDictionary(from url: URL) throws -> NSMutableDictionary {
    let data = try Data(contentsOf: url)
    var format = PropertyListSerialization.PropertyListFormat.binary
    let plist = try PropertyListSerialization.propertyList(
        from: data,
        options: [.mutableContainersAndLeaves],
        format: &format
    )
    guard let dict = plist as? NSMutableDictionary else {
        throw "Property list root is not a dictionary."
    }
    return dict
}

private func clearImmutableForOverwriteIfNeeded(path: String) -> String? {
    let majorVersion = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    guard majorVersion == 16 else { return nil }
    let fm = FileManager.default
    guard let attributes = try? fm.attributesOfItem(atPath: path) else { return nil }
    var updates: [FileAttributeKey: Any] = [:]
    if (attributes[.immutable] as? NSNumber)?.boolValue == true { updates[.immutable] = false }
    if (attributes[.appendOnly] as? NSNumber)?.boolValue == true { updates[.appendOnly] = false }
    guard !updates.isEmpty else { return nil }
    do {
        try fm.setAttributes(updates, ofItemAtPath: path)
        return nil
    } catch {
        return "clear immutable failed: \(error.localizedDescription)"
    }
}

final class pcmanager: ObservableObject {
    @Published var log: String = ""
    @Published var hasOffsets: Bool = false
    @Published var dsrunning: Bool = false
    @Published var dsready: Bool = false
    @Published var dsattempted: Bool = false
    @Published var dsfailed: Bool = false
    @Published var dsprogress: Double = 0.0
    @Published var kernbase: UInt64 = 0
    @Published var kernslide: UInt64 = 0
    @Published var kaccessready: Bool = false
    @Published var kaccesserror: String?
    @Published var fileopinprogress: Bool = false
    @Published var testresult: String?
    #if !DISABLE_REMOTECALL
    @Published var rcrunning: Bool = false
    @Published var eligibilitystate: Bool?
    @Published var eu1progress: Double = 0.0
    @Published var eu1running: Bool = false
    @Published var eu2progress: Double = 0.0
    @Published var eu2running: Bool = false
    @Published var rcLastError: String?
    #endif
    @Published var vfsready: Bool = false
    @Published var vfsinitlog: String = ""
    @Published var vfsattempted: Bool = false
    @Published var vfsfailed: Bool = false
    @Published var vfsrunning: Bool = false
    @Published var vfsprogress: Double = 0.0
    @Published var sbxready: Bool = false
    @Published var sbxattempted: Bool = false
    @Published var sbxfailed: Bool = false
    @Published var sbxrunning: Bool = false
    @Published var rcready: Bool = false
    @Published var rcfailed: Bool = false
    @Published var showrespring: Bool = false
    @Published var showLogs: Bool = false
    @Published var popupRunning: Bool = false
    @Published var lastCleanMessage: String = ""
    @Published var gameSessionReady: Bool = false
    @Published var gameConnecting: Bool = false
    @Published var gameCleanRunning: Bool = false
    @Published var ballRunning: Bool = false
    private var ballHeartbeatTimer: DispatchSourceTimer?
    private var gameConnectCancel = false
    private var ballWanted = false
    // 上次 attach 失败时的游戏 pid；同一个 pid 不再重试，避免把游戏线程留在坏状态后继续崩
    private var failedAttachPid: Int32 = 0

    var sbProc: RemoteCall?
    var ytProc = RemoteCall(process: "youtube", useMigFilterBypass: false)

    static let shared = pcmanager()
    static let fontpath = "/System/Library/Fonts/Core/SFUI.ttf"
    static let italicfontpath = "/System/Library/Fonts/Core/SFUIItalic.ttf"
    static let monofontpath = "/System/Library/Fonts/Core/SFUIMono.ttf"

    init() {}

    struct AppInfo {
        let executable: String
        let displayName: String
        let bundleName: String
        let dataFolder: String
        let bundleFolder: String
    }

    func run(completion: ((Bool) -> Void)? = nil) {
        guard !dsrunning else { return }
        dsrunning = true
        dsready = false
        dsfailed = false
        dsattempted = true
        dsprogress = 0.0
        log = ""
        ds_set_log_callback { messageCStr in
            guard let messageCStr else { return }
            let message = String(cString: messageCStr)
            DispatchQueue.main.async {
                pcmanager.shared.logmsg("(ds) \(message)")
            }
        }
        ds_set_progress_callback { progress in
            DispatchQueue.main.async {
                pcmanager.shared.dsprogress = progress
            }
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = ds_run()
            DispatchQueue.main.async {
                guard let self else { return }
                self.dsrunning = false
                let success = result == 0 && ds_is_ready()
                if success {
                    self.dsready = true
                    self.dsfailed = false
                    self.kernbase = ds_get_kernel_base()
                    self.kernslide = ds_get_kernel_slide()
                    self.logmsg("\n(ds) exploit success!")
                    self.logmsg(String(format: "(ds) kernel_base: 0x%llx", self.kernbase))
                    self.logmsg(String(format: "(ds) kernel_slide: 0x%llx\n", self.kernslide))
                    globallogger.log("(ds) exploit success!")
                    globallogger.log(String(format: "(ds) kernel_base: 0x%llx", self.kernbase))
                    globallogger.log(String(format: "(ds) kernel_slide: 0x%llx", self.kernslide))
                    globallogger.divider()
                } else {
                    self.dsfailed = true
                    self.logmsg("\nexploit failed.\n")
                    globallogger.log("exploit failed.")
                    globallogger.divider()
                }
                self.dsprogress = 1.0
                completion?(success)
            }
        }
    }

    func logmsg(_ message: String) {
        DispatchQueue.main.async {
            self.log += message + "\n"
            globallogger.log(message)
        }
    }

    func kread64(address: UInt64) -> UInt64 {
        guard dsready else { return 0 }
        return ds_kread64(address)
    }

    func kwrite64(address: UInt64, value: UInt64) {
        guard dsready else { return }
        ds_kwrite64(address, value)
    }

    func kread32(address: UInt64) -> UInt32 {
        guard dsready else { return 0 }
        return ds_kread32(address)
    }

    func kwrite32(address: UInt64, value: UInt32) {
        guard dsready else { return }
        ds_kwrite32(address, value)
    }

    func panic() {
        guard dsready else { return }
        globallogger.log("triggering panic")
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            let kernbase = ds_get_kernel_base()
            globallogger.log("writing to read-only memory at kernel base")
            ds_kwrite64(kernbase, 0xDEADBEEF)
        }
    }

    func respring() {
        showrespring = true
    }

    func vfsinit(completion: ((Bool) -> Void)? = nil) {
        guard dsready, hasOffsets, !vfsrunning else { return }
        vfs_setlogcallback(pcmanager.vfslogcallback)
        vfs_setprogresscallback { progress in
            DispatchQueue.main.async {
                pcmanager.shared.vfsprogress = progress
            }
        }
        vfsattempted = true
        vfsfailed = false
        vfsrunning = true
        vfsprogress = 0.0
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let r = vfs_init()
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.vfsready = (r == 0 && vfs_isready())
                if self.vfsready {
                    self.vfsfailed = false
                    self.logmsg("\nvfs ready!\n")
                } else {
                    self.vfsfailed = true
                    self.logmsg("\nvfs init failed.\n")
                }
                self.vfsrunning = false
                self.vfsprogress = 1.0
                completion?(self.vfsready)
            }
        }
    }

    func sbxescape(completion: ((Bool) -> Void)? = nil) {
        guard dsready, hasOffsets, !sbxrunning else { return }
        sbxattempted = true
        sbxfailed = false
        sbxrunning = true
        sbx_setlogcallback(pcmanager.sbxlogcallback)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let r = sbx_escape(ds_get_our_proc())
            DispatchQueue.main.async {
                guard let self else { return }
                self.sbxready = (r == 0)
                if self.sbxready {
                    self.sbxfailed = false
                    self.logmsg("\nsandbox escape ready!\n")
                } else {
                    self.sbxfailed = true
                    self.logmsg("\nsandbox escape failed.\n")
                }
                self.sbxrunning = false
                completion?(self.sbxready)
            }
        }
    }

    private static let sbxlogcallback: @convention(c) (UnsafePointer<CChar>?) -> Void = { msg in
        guard let msg = msg else { return }
        let s = String(cString: msg)
        DispatchQueue.main.async {
            pcmanager.shared.logmsg("(sbx) " + s)
        }
    }

    private static let vfslogcallback: @convention(c) (UnsafePointer<CChar>?) -> Void = { msg in
        guard let msg = msg else { return }
        let s = String(cString: msg)
        DispatchQueue.main.async {
            pcmanager.shared.vfsinitlog += "(vfs) " + s + "\n"
            pcmanager.shared.logmsg("(vfs) " + s)
        }
    }

    func vfslistdir(path: String) -> [(name: String, isDir: Bool)]? {
        guard vfsready else { logmsg(" listdir: not ready (\(path))"); return nil }
        var ptr: UnsafeMutablePointer<vfs_entry_t>?
        var count: Int32 = 0
        let r = vfs_listdir(path, &ptr, &count)
        guard r == 0, let entries = ptr else { logmsg(" listdir failed (\(path)) r=\(r)"); return nil }
        defer { vfs_freelisting(entries) }
        var items: [(String, Bool)] = []
        for i in 0..<Int(count) {
            let e = entries[i]
            let name = withUnsafePointer(to: e.name) { $0.withMemoryRebound(to: CChar.self, capacity: 256) { String(cString: $0) } }
            items.append((name, e.d_type == 2))
        }
        logmsg(" listdir \(path) -> \(items.count)")
        return items.sorted { $0.0.lowercased() < $1.0.lowercased() }
    }

    func vfsread(path: String, maxSize: Int = 512 * 1024) -> Data? {
        guard vfsready else { return nil }
        let fsz = vfs_filesize(path)
        if fsz <= 0 { return nil }
        let toRead = min(Int(fsz), maxSize)
        var buf = [UInt8](repeating: 0, count: toRead)
        let n = vfs_read(path, &buf, toRead, 0)
        if n <= 0 { return nil }
        return Data(buf.prefix(Int(n)))
    }

    func vfswrite(path: String, data: Data) -> Bool {
        guard vfsready else { return false }
        return data.withUnsafeBytes { ptr in
            let n = vfs_write(path, ptr.baseAddress, data.count, 0)
            return n > 0
        }
    }

    func vfssize(path: String) -> Int64 {
        guard vfsready else { return -1 }
        return vfs_filesize(path)
    }

    func vfsoverwritefromlocalpath(target: String, source: String) -> Bool {
        print("(vfs) target \(source) -> \(target)")
        guard vfsready else { print("(vfs) not ready"); return false }
        guard FileManager.default.fileExists(atPath: source) else {
            print("(vfs) source file not found: \(source)"); return false
        }
        let r = vfs_overwritefile(target, source)
        print("(vfs) vfs_overwritefile returned: \(r)")
        if r == 0 { print("(vfs) file overwritten") } else { print("(vfs) failed to overwrite file") }
        return r == 0
    }

    func vfsoverwritewithdata(target: String, data: Data) -> Bool {
        guard vfsready else { return false }
        let tmp = NSTemporaryDirectory() + "vfs_src_\(arc4random()).bin"
        do { try data.write(to: URL(fileURLWithPath: tmp)) } catch { return false }
        let ok = vfsoverwritefromlocalpath(target: target, source: tmp)
        try? FileManager.default.removeItem(atPath: tmp)
        return ok
    }

    private func sbxoverwrite(path: String, data: Data) -> (ok: Bool, message: String) {
        let immutableMessage = clearImmutableForOverwriteIfNeeded(path: path)
        let fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        if fd == -1 {
            let prefix = immutableMessage.map { "\($0), " } ?? ""
            return (false, "\(prefix)sbx open failed: errno=\(errno) \(String(cString: strerror(errno)))")
        }
        defer { close(fd) }
        var total = 0
        let wroteAll = data.withUnsafeBytes { ptr -> Bool in
            guard let base = ptr.baseAddress else { return ptr.count == 0 }
            while total < ptr.count {
                let n = write(fd, base.advanced(by: total), ptr.count - total)
                if n <= 0 { return false }
                total += n
            }
            return true
        }
        if !wroteAll { return (false, "sbx write failed: errno=\(errno) \(String(cString: strerror(errno)))") }
        if ftruncate(fd, off_t(total)) != 0 {
            return (false, "sbx truncate failed: errno=\(errno) \(String(cString: strerror(errno)))")
        }
        return (true, "ok (\(total) bytes)")
    }

    @discardableResult
    func lara_overwritefile(target: String, source: String, fallback_vfs: Bool = true) -> (ok: Bool, message: String) {
        guard FileManager.default.fileExists(atPath: source) else {
            return (false, "source file not found: \(source)")
        }
        let result: (ok: Bool, message: String)
        if sbxready {
            do {
                let data = try Data(contentsOf: URL(fileURLWithPath: source))
                result = sbxoverwrite(path: target, data: data)
            } catch {
                result = (false, "sbx read source failed: \(error.localizedDescription)")
            }
        } else {
            result = (false, "sbx not ready")
        }
        if result.ok { return result }
        guard fallback_vfs else { return result }
        guard vfsready else { return (false, result.message + " | vfs not ready") }
        let ok = vfsoverwritefromlocalpath(target: target, source: source)
        return ok ? (true, "ok (vfs overwrite)") : (false, result.message + " | vfs overwrite failed")
    }

    @discardableResult
    func lara_overwritefile(target: String, data: Data, fallback_vfs: Bool = true) -> (ok: Bool, message: String) {
        let result = sbxready ? sbxoverwrite(path: target, data: data) : (false, "sbx not ready")
        if result.0 { return result }
        guard fallback_vfs else { return result }
        guard vfsready else { return (false, result.1 + ", vfs not ready") }
        let ok = vfsoverwritewithdata(target: target, data: data)
        return ok ? (true, "vfs overwrite ok") : (false, result.1 + ", vfs overwrite failed")
    }

    func vfszeropage(at path: String, dumb: Bool) -> Bool {
        if dumb {
            guard vfsready else { self.logmsg("(vfs) zerofile failed (vfs not ready)"); return false }
            let ok = path.withCString { vfs_zerofile($0) } == 0
            if !ok { self.logmsg("(vfs) zerofile failed"); return false }
            self.logmsg("(vfs) zeroed \(path)")
            return true
        } else {
            let result = path.withCString { cpath in vfs_zeropage(cpath, 0) }
            if result != 0 { self.logmsg("(vfs) zeropage failed"); return false }
            self.logmsg("(vfs) zeroed first page of \(path)")
            return true
        }
    }

    func sbxgettoken(pid: Int32) -> UInt64? {
        let addr = sbx_gettoken(pid)
        guard addr != 0 else { return nil }
        return addr
    }

    func sbxgettokenstring(pid: Int32) -> String? {
        guard let cstr = sbx_copytoken(pid) else { return nil }
        defer { sbx_freestr(cstr) }
        return String(cString: cstr)
    }

    func sbxissuetoken(extClass: String, path: String) -> String? {
        guard let cstr = sbx_issue_token(extClass, path) else { return nil }
        defer { sbx_freestr(cstr) }
        return String(cString: cstr)
    }

    func sbxelevate() {
        DispatchQueue.main.async { sbx_elevate(); }
    }

    func isapfs(_ path: String) -> Bool {
        var s = statfs()
        guard path.withCString({ statfs($0, &s) }) == 0 else { return false }
        let fstypename = s.f_fstypename
        return withUnsafePointer(to: fstypename) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: MemoryLayout.size(ofValue: fstypename)) {
                String(cString: $0) == "apfs"
            }
        }
    }

    func PPHelper() -> Bool {
        do {
            let fm = FileManager.default
            let dataFolder = "/private/var/mobile/Containers/Data/Application"
            let bundleFolder = "/private/var/containers/Bundle/Application"
            var bundleIDs = ["com.apple.PosterBoard"]
            if UIDevice.current.userInterfaceIdiom == .phone {
                bundleIDs.append("com.apple.CarPlayWallpaper")
            }
            guard let appList = getAppList() else { return false}
            var hashes: [String:String] = [:]
            for bundleID in bundleIDs {
                if let appInfo = appList[bundleID] {
                    hashes[bundleID] = appInfo.dataFolder
                } else {
                    logmsg("Could not find app with bundle ID \(bundleID).")
                    return false
                }
            }
            var PPbundleID = "com.leemin.Pocket-Poster"
            for (bundleID, info) in appList {
                if info.executable == "Pocket Poster" { PPbundleID = bundleID; break }
                else if info.executable == "LiveContainer" { PPbundleID = bundleID }
            }
            if let PPHash = appList[PPbundleID]?.dataFolder {
                for bundleID in hashes.keys {
                    let fileName = "Nugget" + bundleID.replacingOccurrences(of: "com.apple.", with: "") + "Hash"
                    let content = hashes[bundleID]!
                    let filePath = dataFolder + "/" + PPHash + "/Documents/" + fileName
                    try content.write(to: URL(fileURLWithPath: filePath), atomically: true, encoding: .utf8)
                    logmsg("Wrote hash \(content) to \(filePath)")
                }
                return true
            } else {
                logmsg("Please install Pocket Poster before using Pocket Poster Helper. If you do have Pocket Poster installed, make sure you did not modify the bundle ID. If you installed Pocket Poster inside of LiveContainer, make sure you also did not modify the bundle ID of LiveContainer.")
                return false
            }
        } catch {
            logmsg("Error with Pocket Poster Helper: \(error.localizedDescription)")
            return false
        }
    }

    func getAppList() -> [String:AppInfo]? {
        let fm = FileManager.default
        let dataFolder = "/private/var/mobile/Containers/Data/Application"
        let bundleFolder = "/private/var/containers/Bundle/Application"
        var appList: [String:AppInfo] = [:]
        do {
            let appData = try fm.contentsOfDirectory(atPath: dataFolder)
            for app in appData {
                if let plist = NSDictionary(contentsOf: URL(fileURLWithPath: dataFolder + "/" + app + "/.com.apple.mobile_container_manager.metadata.plist")),
                   let bundleID = plist["MCMMetadataIdentifier"] as? String {
                    appList[bundleID] = AppInfo(executable: "", displayName: "", bundleName: "", dataFolder: app, bundleFolder: "")
                }
            }
            let appBundles = try fm.contentsOfDirectory(atPath: bundleFolder)
            for app in appBundles {
                let appPath = bundleFolder + "/" + app
                let contents = try fm.contentsOfDirectory(atPath: appPath)
                for item in contents {
                    if item.hasSuffix(".app") {
                        if let plist = NSDictionary(contentsOf: URL(fileURLWithPath: appPath + "/" + item + "/Info.plist")),
                           let bundleID = plist["CFBundleIdentifier"] as? String {
                            let executable = plist["CFBundleExecutable"] as? String ?? ""
                            let displayName = plist["CFBundleDisplayName"] as? String ?? ""
                            let bundleName = plist["CFBundleName"] as? String ?? ""
                            let dataFolderID = appList[bundleID]?.dataFolder ?? ""
                            let appInfo = AppInfo(executable: executable, displayName: displayName, bundleName: bundleName, dataFolder: dataFolderID, bundleFolder: app)
                            appList[bundleID] = appInfo
                        }
                        break
                    }
                }
            }
        } catch {
            logmsg("Error getting app list: \(error.localizedDescription)")
            return nil
        }
        return appList
    }

    func setplistvalue(path: String, key: (key: String, value: Any?), force: Bool = false) -> (ok: Bool, message: String) {
        do {
            let fm = FileManager.default
            var dict = NSMutableDictionary()
            if !fm.fileExists(atPath: path) {
                if !force { return (false, "file at \(path) does not exist or couldn't be found") }
            } else {
                dict = try loadMutablePropertyListDictionary(from: URL(fileURLWithPath: path))
            }
            if let value = key.value { dict[key.key] = value } else { dict.removeObject(forKey: key.key) }
            let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0)
            let result = self.lara_overwritefile(target: path, data: data)
            if result.ok { return (true, "overwrote plist at path \(path)") }
            else { return(false, "overwrite failed: \(result.message)") }
        } catch {
            return (false, "an error occurred: \(error)")
        }
    }

    func getplistvalue(path: String, key: String) -> (ok: Bool, message: String, value: Any?) {
        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: path) {
                let dict = try loadMutablePropertyListDictionary(from: URL(fileURLWithPath: path))
                if let value = dict[key] { return (true, "success", value) }
                else { return (false, "key \(key) not found", nil) }
            } else {
                return (false, "file at \(path) does not exist or couldn't be found", nil)
            }
        } catch {
            return (false, "an error occurred: \(error)", nil)
        }
    }

    @discardableResult
    func apfsown(path: String, uid: UInt32, gid: UInt32) -> Bool {
        if !isapfs(path) { print("\(path) is apfs!") }
        let result = path.withCString { cPath in apfs_own(cPath, uid_t(uid), gid_t(gid)) }
        if result != 0 { print("failed to chown \(path)"); return false }
        print("changed owner of \(path) to \(uid):\(gid)!")
        return true
    }

    // ── RemoteCall ──

    #if !DISABLE_REMOTECALL
    func rcinit(process: String, migbypass: Bool = false, completion: ((Bool) -> Void)? = nil) {
        guard dsready, !rcready else { completion?(false); return }
        rcrunning = true
        rcLastError = nil
        logmsg("initializing remote call on \(process)...")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.sbProc = RemoteCall(process: process, useMigFilterBypass: migbypass)
            DispatchQueue.main.async {
                guard let self = self else { return }
                let success = self.sbProc != nil
                if success {
                    if let proc = self.sbProc {
                        arc_use_existing_remote_call(Unmanaged.passUnretained(proc).toOpaque())
                    }
                    self.logmsg("remote call initialized on \(process)")
                    self.rcLastError = nil
                    self.rcrunning = false
                    self.rcready = true
                } else {
                    self.logmsg("remote call init failed on \(process)")
                    let error = RemoteCall.lastInitError()
                    self.rcLastError = error
                    if let error, !error.isEmpty {
                        self.logmsg("remote call init failed on \(process): \(error)")
                    } else {
                        self.logmsg("remote call init failed on \(process)")
                    }
                    self.rcrunning = false
                }
                completion?(success)
            }
        }
    }

    func rcinitDaemon(serviceName: String, framework: String? = nil, process: String, migbypass: Bool = false, completion: ((RemoteCall?) -> Void)? = nil) {
        guard dsready, let sbProc else { completion?(nil); return }
        rcrunning = true
        logmsg("initializing remote call on \(process)...")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            if process.withCString({ proc_find_by_name($0) == 0 }) {
                wake_up_daemon(sbProc, serviceName, framework)
                sleep(1)
            }
            let proc = RemoteCall(process: process, useMigFilterBypass: migbypass)
            completion?(proc)
            DispatchQueue.main.async {
                guard let self = self else { return }
                let success = proc != nil
                if success {
                    self.logmsg("remote call initialized on \(process)")
                    self.rcrunning = false
                } else {
                    let error = RemoteCall.lastInitError()
                    if let error, !error.isEmpty {
                        self.logmsg("remote call init failed on \(process): \(error)")
                    } else {
                        self.logmsg("remote call init failed on \(process)")
                    }
                    self.rcrunning = false
                }
            }
        }
    }

    func rcdestroy(completion: (() -> Void)? = nil) {
        guard rcready else { return }
        logmsg("destroying remote call session...")
        rcready = false
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.sbProc?.destroy()
            DispatchQueue.main.async {
                self?.logmsg("remote call session destroyed")
                completion?()
            }
        }
    }

    func stashKRWToLaunchd(completion: ((Bool) -> Void)? = nil) {
        guard dsready, !rcrunning else { completion?(false); return }
        rcrunning = true
        rcLastError = nil
        logmsg("(persist) manually transferring KRW primitives to launchd...")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let success = transfer_krw_to_launchd()
            DispatchQueue.main.async {
                guard let self else { return }
                self.rcrunning = false
                if success {
                    self.rcLastError = nil
                    self.logmsg("(persist) manual KRW transfer to launchd succeeded")
                } else {
                    let error = RemoteCall.lastInitError()
                    self.rcLastError = error
                    if let error, !error.isEmpty {
                        self.logmsg("(persist) manual KRW transfer to launchd failed: \(error)")
                    } else {
                        self.logmsg("(persist) manual KRW transfer to launchd failed")
                    }
                }
                completion?(success)
            }
        }
    }

    func rccall(name: String, args: [UInt64] = [], timeout: Int32 = 100) -> UInt64 {
        guard rcready else { return 0 }
        let RTLD_DEFAULT = UnsafeMutableRawPointer(bitPattern: -2)
        let ptr = dlsym(RTLD_DEFAULT, name)
        var argsCopy = args
        return name.withCString { (cName: UnsafePointer<CChar>) -> UInt64 in
            UInt64(argsCopy.withUnsafeMutableBufferPointer { buffer in
                sbProc?.doStable(
                    withTimeout: timeout,
                    functionName: UnsafeMutablePointer(mutating: cName),
                    functionPointer: ptr,
                    args: buffer.baseAddress,
                    argCount: UInt(args.count)
                ) ?? 0
            })
        }
    }
    #endif

    // ── 设备清理 ──

    func runClean(index: Int) {
        let names = ["清理 Keychain", "清理和平精英黑设备", "清理系统残留", "变更设备标识符", "深度清理 Keychain 残留", "一键新机"]
        let name = (index >= 0 && index < names.count) ? names[index] : "清理"
        logmsg("[CLEAN] \(name) 开始")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            switch index {
            case 0: CleanerCore.cleanKeychain()
            case 1: CleanerCore.cleanDeviceBlack()
            case 2: CleanerCore.cleanSystemResidue()
            case 3: CleanerCore.changeIdentifiers()
            case 4: CleanerCore.deepCleanKeychain()
            case 5: CleanerCore.oneKeyNewDevice()
            default: break
            }
            DispatchQueue.main.async {
                self?.lastCleanMessage = "\(name) 完成"
                self?.logmsg("[CLEAN] \(name) 完成")
            }
        }
    }

    // ── 游戏内弹窗 ──

    func startPopup() {
        guard !popupRunning else { return }
        guard dsready else { logmsg("[POPUP] 需要先完成内核读写"); return }
        guard rcready else { logmsg("[POPUP] 需要先初始化远程调用"); return }
        popupRunning = true
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            let ok = pc_overlay_init()
            if ok {
                let rows = ["① 清理 Keychain", "② 清理和平精英黑设备", "③ 清理系统残留", "④ 变更设备标识符", "⑤ 深度清理 Keychain 残留", "⑥ 一键新机"]
                let cstrs: [UnsafeMutablePointer<CChar>?] = rows.map { strdup($0) } + [nil]
                var rowPtrs: [UnsafePointer<CChar>?] = cstrs.map { $0.map { UnsafePointer($0) } }
                rowPtrs.withUnsafeBufferPointer { buf in
                    pc_overlay_show("PeaceClean 设备清理", "PEACECLEAN · DEVICE CLEANER", buf.baseAddress, Int32(rows.count))
                }
                for p in cstrs { if let p = p { free(p) } }
            }
            DispatchQueue.main.async {
                if ok {
                    self?.logmsg("[POPUP] 游戏内弹窗已显示")
                } else {
                    self?.logmsg("[POPUP] 弹窗初始化失败")
                    self?.popupRunning = false
                }
            }
        }
    }

    func stopPopup() {
        guard popupRunning else { return }
        logmsg("[POPUP] 关闭弹窗")
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            pc_overlay_shutdown()
            DispatchQueue.main.async {
                self?.popupRunning = false
            }
        }
    }

    // ── 游戏进程清理（方案 B：RemoteCall 到 ShadowTrackerExtra） ──

    func startGameSession() {
        guard dsready else { logmsg("[GAME] 需要先完成内核读写"); return }
        if gameSessionReady {
            if ballWanted { ballWanted = false; startGameBall() }
            return
        }
        guard !gameConnecting else { return }
        let pidNow = pc_gameclean_game_pid()
        if pidNow == 0 {
            logmsg("[GAME] 没找到游戏进程，请先启动和平精英")
            return
        }
        if failedAttachPid != 0 && pidNow == failedAttachPid {
            logmsg("[GAME] 上次连接失败（pid \(pidNow)）：请先重启游戏再试，避免重复 attach 导致闪退")
            return
        }
        // 游戏在前台时 RemoteCall 才能成立（游戏在后台会被系统挂起，等不到它的线程异常）。
        // 打开静音后台音频，PeaceClean 切到后台也不会被挂起，这样边切到游戏边连接。
        pc_keepalive_start()
        gameConnecting = true
        gameConnectCancel = false
        logmsg("[GAME] 正在连接游戏进程：请现在切到和平精英（保持游戏在前台），连接会自动完成...")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            if self?.gameConnectCancel ?? true { return }
            // 只尝试一次：失败时不自动重复 attach，避免游戏异常退出后持续触发 RemoteCall。
            let ok = pc_gameclean_init()
            let msg = String(cString: pc_gameclean_last_message())
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.gameConnecting = false
                self.gameSessionReady = ok
                if ok {
                    self.logmsg("[GAME] 游戏进程远程会话就绪")
                    if self.ballWanted { self.ballWanted = false; self.startGameBall() }
                } else {
                    self.ballWanted = false
                    let badPid = pc_gameclean_game_pid()
                    self.failedAttachPid = badPid
                    pc_keepalive_stop()
                    self.logmsg("[GAME] 连接失败，已停止重试：\(msg)")
                    self.logmsg("[GAME] 未执行 dylib 注入；请重启游戏后再连接（已锁定 pid \(badPid)）")
                }
            }
        }
    }

    func endGameSession() {
        if gameConnecting {
            gameConnectCancel = true
            ballWanted = false
            logmsg("[GAME] 已请求取消连接")
            return
        }
        guard gameSessionReady else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            pc_gameclean_shutdown()
            DispatchQueue.main.async {
                self?.gameSessionReady = false
                self?.logmsg("[GAME] 游戏进程远程会话已关闭")
            }
        }
    }

    func runGameClean(index: Int) {
        guard gameSessionReady else { logmsg("[GAME] 先建立游戏进程会话"); return }
        guard !gameCleanRunning else { return }
        gameCleanRunning = true
        let names = ["游戏 Keychain", "游戏标识符(读取)", "游戏残留(读取)"]
        let name = (index >= 0 && index < names.count) ? names[index] : "游戏清理"
        logmsg("[GAME] \(name) 开始")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var ok = false
            switch index {
            case 0: ok = pc_gameclean_keychain()
            case 1: ok = pc_gameclean_identifiers()
            case 2: ok = pc_gameclean_residue()
            default: ok = pc_gameclean_all()
            }
            let detail = String(cString: pc_gameclean_last_message())
            DispatchQueue.main.async {
                self?.gameCleanRunning = false
                self?.lastCleanMessage = "\(name) \(ok ? "完成" : "失败")"
                self?.logmsg("[GAME] \(name) \(ok ? "完成" : "失败") \(detail)")
            }
        }
    }

    // ── 游戏内悬浮球（注入 PeaceCleanBall.dylib） ──

    // 点「注入游戏内悬浮球」：未连接时先让 startGameSession 连接（连接成功后自动注入）
    func requestGameBall() {
        if ballRunning { logmsg("[BALL] 悬浮球已注入"); return }
        ballWanted = true
        if gameSessionReady {
            ballWanted = false
            startGameBall()
        } else {
            logmsg("[BALL] 请切到和平精英：连接成功后会立即注入悬浮球")
            startGameSession()
        }
    }

    func startGameBall() {
        guard gameSessionReady else { logmsg("[BALL] 先连接游戏进程会话"); return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // 写 PeaceClean pid，dylib 的看门狗靠它判断本 App 是否已退出
            try? "\(getpid())".write(toFile: "/tmp/.peaceclean_host_pid", atomically: true, encoding: .utf8)
            let ok = pc_ball_inject()
            let msg = String(cString: pc_ball_last_message())
            DispatchQueue.main.async {
                self?.ballRunning = ok
                self?.logmsg("[BALL] \(ok ? "悬浮球已注入" : "注入失败") \(msg)")
                if ok { self?.startBallHeartbeat() }
            }
        }
    }

    private func startBallHeartbeat() {
        stopBallHeartbeat()
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        t.schedule(deadline: .now(), repeating: 1.0)
        t.setEventHandler { [weak self] in
            pc_ball_heartbeat()
            // 游戏内点了「清理完成并移除悬浮球」会写标记文件，这里负责真正 dlclose 卸载
            if pc_ball_unload_if_requested() {
                DispatchQueue.main.async {
                    self?.ballRunning = false
                    self?.stopBallHeartbeat()
                    self?.logmsg("[BALL] 悬浮球已按要求卸载（dlclose）")
                }
            }
        }
        t.resume()
        ballHeartbeatTimer = t
        pc_ball_heartbeat()
    }

    private func stopBallHeartbeat() {
        ballHeartbeatTimer?.cancel()
        ballHeartbeatTimer = nil
    }

    func stopGameBallOnExit(completion: (() -> Void)? = nil) {
        guard ballRunning else { completion?(); return }
        ballRunning = false
        stopBallHeartbeat()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = pc_ball_shutdown_remote()
            DispatchQueue.main.async {
                self?.logmsg("[BALL] PeaceClean 退出，已移除游戏内悬浮球")
                completion?()
            }
        }
    }

    // 免注入的残留清理（不需要连接游戏进程，不碰游戏线程）
    func runContainerResidueClean() {
        guard !gameCleanRunning else { return }
        gameCleanRunning = true
        logmsg("[SAFE] 免注入清理游戏残留（按数据容器）...")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let ok = pc_gameclean_residue_by_container()
            let msg = String(cString: pc_gameclean_last_message())
            DispatchQueue.main.async {
                self?.gameCleanRunning = false
                self?.lastCleanMessage = "游戏残留 \(ok ? "已清理" : "清理失败")"
                self?.logmsg("[SAFE] \(msg)")
            }
        }
    }
}
