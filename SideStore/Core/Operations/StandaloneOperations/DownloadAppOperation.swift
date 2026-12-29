//
//  DownloadAppOperation.swift
//  AltStore
//
//  Created by Riley Testut on 6/10/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

import Foundation
import UniformTypeIdentifiers
import SideSign

final class DownloadAppOperation: BasePipelineOperation<InstallAppOperationContext, ALTApplication>, @unchecked Sendable {
    private(set) var app: AppProtocol

    private let appName: String
    private let bundleIdentifier: String
    private var sourceURL: URL?
    private let destinationURL: URL

    private let session = URLSession(configuration: .default)
    private let temporaryDirectory = FileManager.default.uniqueTemporaryURL()
    private var activeDownloadTask: URLSessionDownloadTask?

    override func cancel() {
        super.cancel()
        self.activeDownloadTask?.cancel()
        XixFastDownloader.shared.cancel(bundleID: self.bundleIdentifier)
    }

    init(app: AppProtocol, destinationURL: URL, context: InstallAppOperationContext) throws {
        self.app = app

        self.appName = app.name
        self.bundleIdentifier = context.bundleIdentifier
        self.sourceURL = app.url
        self.destinationURL = destinationURL

        try super.init(context: context)
    }

    override func execute(parentProgress: Progress?) async throws -> ALTApplication {
        let startTime = CFAbsoluteTimeGetCurrent()
        debugLog("[DownloadAppOperation] execute() started")
        defer {
            let elapsed = CFAbsoluteTimeGetCurrent() - startTime
            debugLog("[DownloadAppOperation] execute() took: \(String(format: "%.3fs", elapsed))")
        }
        try await super.executePreconditionCheck(parentProgress: parentProgress)
        
        defer {
            if FileManager.default.fileExists(atPath: self.temporaryDirectory.path) {
                do {
                    try FileManager.default.removeItem(at: self.temporaryDirectory)
                } catch {
                    debugLog("[DownloadAppOperation] Failed to remove DownloadAppOperation temporary directory: \(self.temporaryDirectory). \(error)")
                }
            }
        }
        
        if self.isCancelled { throw OperationError.cancelled }
        if let error = self.context.error { throw error }
        
        debugLog("[DownloadAppOperation] Downloading App: \(self.bundleIdentifier)")

        do {
            var appVersion: AppVersion?

            if let version = app as? AppVersion {
                appVersion = version
            } else if let storeApp = app as? StoreApp {
                guard let latestVersion = storeApp.latestAvailableVersion else {
                    throw OperationError.missingUpdate(appName: self.appName)
                }

                // Attempt to download latest _available_ version, and fall back to older versions if necessary.
                appVersion = latestVersion
            }

            if let appVersion {
                try self.verify(appVersion)
                
                // set release Track for install/update
                if let track = appVersion.releaseTrack {
                    self.context.releaseTrack = track
                }
            }

            return try await self.download(appVersion ?? app)
            
        } catch let error as VerificationError where error.code == .iOSVersionNotSupported {
            let handler = self.context.handler.unsupportedVersionHandler
            guard let storeApp = app.storeApp,
                  let latestSupportedVersion = storeApp.latestSupportedVersion,
                  case let version = latestSupportedVersion.version,
                  version != storeApp.installedApp?.version
            else {
                throw error
            }

            if let installedApp = storeApp.installedApp {
                // guard !installedApp.matches(latestSupportedVersion) else { return self.finish(.failure(error)) }
                guard installedApp.hasUpdate else {
                    throw error
                }
            }

            let localizedVersion = latestSupportedVersion.localizedVersion
            let shouldDownload = try await handler.resolveUnsupportediOSVersion(
                errorDescription: error.localizedDescription,
                appName: self.appName,
                compatibleVersion: localizedVersion
            )

            if shouldDownload {
                return try await self.download(latestSupportedVersion)
            } else {
                throw OperationError.cancelled
            }
        }
    }

    private func verify(_ version: AppVersion) throws {
        if let minOSVersion = version.minOSVersion, !ProcessInfo.processInfo.isOperatingSystemAtLeast(minOSVersion) {
            throw VerificationError.iOSVersionNotSupported(app: version, requiredOSVersion: minOSVersion)
        } else if let maxOSVersion = version.maxOSVersion, ProcessInfo.processInfo.operatingSystemVersion > maxOSVersion {
            throw VerificationError.iOSVersionNotSupported(app: version, requiredOSVersion: maxOSVersion)
        }
    }
    
    private func download(@Managed _ app: AppProtocol) async throws -> ALTApplication {
        guard let sourceURL = self.sourceURL else {
            throw OperationError.invalidParameters("Missing download URL for '\(self.appName)'.")
        }
        if let appVersion = app as? AppVersion {
            // All downloads go through this path, and `app` is
            // always an AppVersion if downloading from a source,
            // so context.appVersion != nil means downloading from source.
            self.context.appVersion = appVersion
        }
        
        let appBundle = try await downloadIPA(from: sourceURL)
        
        if self.context.bundleIdentifier == StoreApp.dolphinAppID, self.context.bundleIdentifier != appBundle.bundleIdentifier {
            // Manually update the app's bundle identifier to match the one specified in the source.
            // This allows people who previously installed the app to still update and refresh normally.
            try? appBundle.updateInfoPlist(with: [kCFBundleIdentifierKey as String: StoreApp.dolphinAppID])
        }
        
        let dependencies = try await self.downloadDependencies(for: appBundle)
        if !dependencies.isEmpty {
            self.debugLog("[DownloadAppOperation] Downloaded \(dependencies.count) dependencies for \(appBundle.name): \(dependencies.map(\.lastPathComponent))")
        }
        
        debugLog("[DownloadAppOperation] Moving extracted bundle from \(appBundle.fileURL.path) to destination \(self.destinationURL.path)")
        try FileManager.default.moveItem(at: appBundle.fileURL, to: self.destinationURL, shouldReplace: true)
        debugLog("[DownloadAppOperation] Moving bundle to destination succeeded")
        
        guard let movedAppBundle = ALTApplication(fileURL: self.destinationURL) else {
            throw OperationError.missingAppBundle(reason: "Could not load moved app bundle at '\(self.destinationURL.lastPathComponent)'")
        }
        self.setProgress(100)
        return movedAppBundle
    }
    
    func downloadIPA(from sourceURL: URL) async throws -> ALTApplication {
        let fileURL: URL
        
        if sourceURL.isFileURL {
            fileURL = sourceURL
            self.setProgress(75)
        } else {
            // Regular app
            fileURL = try await downloadFile(from: sourceURL)
        }
        
        defer {
            if !sourceURL.isFileURL && FileManager.default.fileExists(atPath: fileURL.path) {
                try? FileManager.default.removeItem(at: fileURL)
            }
        }
        
        guard let resourceValues = try? fileURL.resourceValues(forKeys: [.isDirectoryKey]) else {
            throw OperationError.missingAppBundle(reason: "File does not exist at '\(fileURL.lastPathComponent)'")
        }
        
        try FileManager.default.createDirectory(at: self.temporaryDirectory, withIntermediateDirectories: true, attributes: nil)
        
        let appBundleURL: URL
        
        if resourceValues.isDirectory == true {
            // Directory, so assuming this is .app bundle.
            guard ALTApplication(fileURL: fileURL) != nil else {
                throw OperationError.missingAppBundle(reason: "Directory at '\(fileURL.lastPathComponent)' is not a valid bundle directory")
            }
            
            appBundleURL = self.temporaryDirectory.appendingPathComponent(fileURL.lastPathComponent)
            try FileManager.default.copyItem(at: fileURL, to: appBundleURL)
        } else {
            // File, so assuming this is a .ipa file.
            appBundleURL = try FileManager.default.unzipAppBundle(at: fileURL, toDirectory: self.temporaryDirectory)
            
            // Use context's temporaryDirectory to ensure .ipa isn't deleted before we're done installing.
            let ipaURL = self.context.temporaryDirectory.appendingPathComponent("App.ipa")
            try FileManager.default.copyItem(at: fileURL, to: ipaURL)
            
            self.context.ipaURL = ipaURL
        }
        
        guard let appBundle = ALTApplication(fileURL: appBundleURL) else {
            throw OperationError.missingAppBundle(reason: "Could not load unzipped app bundle at '\(appBundleURL.lastPathComponent)'")
        }

        // perform cleanup of the temp files
        if !sourceURL.isFileURL && FileManager.default.fileExists(atPath: fileURL.path) {
            verboseLog("[DownloadAppOperation] Removing downloaded temp file at: \(fileURL.path)")
            do {
                try FileManager.default.removeItem(at: fileURL)
            } catch {
                verboseLog("[DownloadAppOperation] Removing downloaded temp error: \(error)")
            }
        }

        return appBundle
    }
    
    func downloadFile(from downloadURL: URL) async throws -> URL {
        debugLog("[DownloadAppOperation] download started: \(downloadURL)")
        // Xix: 镜像测速 + 多连接分片 + 后台断点续传。
        let fileURL = try await XixFastDownloader.shared.download(
            url: downloadURL, bundleID: self.bundleIdentifier, progress: self.progress)
        self.setProgress(75)
        return fileURL
    }
    
    
    private func downloadDependencies(for appBundle: ALTApplication) async throws -> Set<URL> {
        guard FileManager.default.fileExists(atPath: appBundle.bundle.altstorePlistURL.path) else {
            return []
        }
        
        let data = try Data(contentsOf: appBundle.bundle.altstorePlistURL)
        let altstorePlist = try PropertyListDecoder().decode(AltStorePlist.self, from: data)
                    
        var dependencyURLs = Set<URL>()
        
        for dependency in altstorePlist.dependencies {
            let fileURL = try await self.download(dependency, for: appBundle)
            dependencyURLs.insert(fileURL)
        }
        
        return dependencyURLs
    }
    
    private func download(_ dependency: Dependency, for appBundle: ALTApplication) async throws -> URL {
        do {
            let (fileURL, _) = try await self.session.download(from: dependency.downloadURL)
            defer { try? FileManager.default.removeItem(at: fileURL) }
            
            let path = dependency.path ?? dependency.preferredFilename
            let destinationURL = appBundle.fileURL.appendingPathComponent(path)
            
            let directoryURL = destinationURL.deletingLastPathComponent()
            if !FileManager.default.fileExists(atPath: directoryURL.path) {
                try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            }
            
            try FileManager.default.copyItem(at: fileURL, to: destinationURL, shouldReplace: true)
            return destinationURL
        } catch let error as NSError {
            let localizedFailure = String(format: NSLocalizedString("The dependency '%@' could not be downloaded.", comment: ""), dependency.preferredFilename)
            throw error.withLocalizedFailure(localizedFailure)
        }
    }
}


extension DownloadAppOperation {
    struct AltStorePlist: Decodable {
        private enum CodingKeys: String, CodingKey {
            case dependencies = "ALTDependencies"
        }

        var dependencies: [Dependency]
    }
    
    struct Dependency: Decodable {
        var downloadURL: URL
        var path: String?
        
        var preferredFilename: String {
            let preferredFilename = self.path.map { ($0 as NSString).lastPathComponent } ?? self.downloadURL.lastPathComponent
            return preferredFilename
        }
        
        init(from decoder: Decoder) throws {
            enum CodingKeys: String, CodingKey {
                case downloadURL
                case path
            }
            
            let container = try decoder.container(keyedBy: CodingKeys.self)
            
            let urlString = try container.decode(String.self, forKey: .downloadURL)
            let path = try container.decodeIfPresent(String.self, forKey: .path)
            
            guard let downloadURL = URL(string: urlString) else {
                throw DecodingError.dataCorruptedError(forKey: .downloadURL, in: container, debugDescription: "downloadURL is not a valid URL.")
            }
            
            self.downloadURL = downloadURL
            self.path = path
        }
    }
}

private final class DownloadProgressDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    var backgroundCompletionHandler: (() -> Void)?
    let progress: Progress
    weak var task: URLSessionDownloadTask?
    private var lastLoggedPercent: Int = -1
    private var lastLogTime: CFAbsoluteTime = 0
    private var continuation: ((Result<URL, Error>) -> Void)?
    private var hasResumed = false
    private let lock = NSLock()
    
    init(progress: Progress, completion: @escaping (Result<URL, Error>) -> Void) {
        self.progress = progress
        self.continuation = completion
        super.init()
    }
    
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesExpectedToWrite > 0 {
            let fraction = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
            self.progress.completedUnitCount = Int64(fraction * 75.0)
            let percent = Int(fraction * 100.0)
            let now = CFAbsoluteTimeGetCurrent()
            if percent != self.lastLoggedPercent && (now - self.lastLogTime >= 0.3 || percent == 100) {
                self.lastLoggedPercent = percent
                self.lastLogTime = now
                debugLog("[DownloadAppOperation] Download transfer: \(percent)% (\(ByteCountFormatter.string(fromByteCount: totalBytesWritten, countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: totalBytesExpectedToWrite, countStyle: .file)))")
            }
        } else {
            let mbWritten = Double(totalBytesWritten) / (1024.0 * 1024.0)
            let estimatedFraction = min(0.95, mbWritten / 100.0)
            self.progress.completedUnitCount = Int64(estimatedFraction * 75.0)
            let percent = Int(estimatedFraction * 100.0)
            let now = CFAbsoluteTimeGetCurrent()
            if percent != self.lastLoggedPercent && (now - self.lastLogTime >= 0.3 || percent == 100) {
                self.lastLoggedPercent = percent
                self.lastLogTime = now
                debugLog("[DownloadAppOperation] Download transfer: \(percent)% (\(ByteCountFormatter.string(fromByteCount: totalBytesWritten, countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: totalBytesExpectedToWrite, countStyle: .file)))")
            }
        }
    }
    
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        defer { session.finishTasksAndInvalidate() }
        if let resp = downloadTask.response as? HTTPURLResponse {
            debugLog("[DownloadAppOperation] downloadFile: completed with status \(resp.statusCode) at \(location.path)")
            if resp.statusCode == 403 {
                finish(with: .failure(URLError(.noPermissionsToReadFile)))
                return
            }
            if resp.statusCode == 404 {
                let error = CocoaError(.fileNoSuchFile, userInfo: [NSURLErrorKey: downloadTask.originalRequest?.url ?? location])
                finish(with: .failure(error))
                return
            }
        }
        let tempDestination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".tmp")
        do {
            try FileManager.default.moveItem(at: location, to: tempDestination)
            finish(with: .success(tempDestination))
        } catch {
            finish(with: .failure(error))
        }
    }
    
    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession)
    {
        DispatchQueue.main.async { [weak self] in
            self?.backgroundCompletionHandler?()
            self?.backgroundCompletionHandler = nil
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error {
            session.invalidateAndCancel()
            finish(with: .failure(error))
        }
    }
    
    private func finish(with result: Result<URL, Error>) {
        lock.lock()
        defer { lock.unlock() }
        guard !hasResumed else { return }
        hasResumed = true
        continuation?(result)
        continuation = nil
    }
}

// MARK: - Xix 加速下载：镜像测速 + 多连接分片 + 后台断点续传 + 速度上报
//
// GitHub 直链自动生成 ghproxy 等镜像候选，并发探测选最快；支持
// Range 且文件够大时 4 连接分片（后台 URLSession downloadTask，
// 切后台继续下）；分片落盘在 Application Support，回来/重开只补
// 没下完的分片，不从零重下。失败自动回退下一候选，最后直链。
// 速度/进度写入 UserDefaults，下载中心直接读；暂停/继续走
// task.suspend()/resume()。
final class XixFastDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable
{
    static let shared = XixFastDownloader()

    private let lock = NSLock()
    private var jobs: [String: Job] = [:]          // bundleID -> job
    private var taskJob: [Int: String] = [:]       // taskIdentifier -> bundleID
    var backgroundCompletionHandler: (() -> Void)?
    var sessionForBackgroundEvents: URLSession { session }
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: "com.aix.xix.downloads")
        config.sessionSendsLaunchEvents = true
        config.isDiscretionary = false
        config.httpMaximumConnectionsPerHost = 8
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    private final class Job: @unchecked Sendable
    {
        let bundleID: String
        let key: String
        var candidates: [URL]
        var candidateIndex = 0
        var totalSize: Int64 = 0
        var chunkCount = 1
        var chunkSizes: [Int64] = []
        var chunkWritten: [Int64] = []
        var chunkBase: [Int64] = []      // 本次任务开始前分片已有字节（续传）
        var maxWritten: Int64 = 0        // 进度只进不退（回退镜像不归零）
        var retries = 0
        var remaining = 0
        var tasks: [URLSessionDownloadTask] = []
        var progress: Progress?
        var completion: ((Result<URL, Error>) -> Void)?
        var finished = false
        var lastBytes: Int64 = 0
        var lastTime = CFAbsoluteTimeGetCurrent()
        var speed: Double = 0
        init(bundleID: String, key: String, candidates: [URL]) {
            self.bundleID = bundleID; self.key = key; self.candidates = candidates
        }
    }

    // MARK: 速度/状态上报（下载中心读）
    static func speedText(bundleID: String) -> String?
    {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: "xix.dl.paused.\(bundleID)") { return "已暂停" }
        let speed = defaults.double(forKey: "xix.dl.speed.\(bundleID)")
        guard speed > 0 else { return nil }
        return ByteCountFormatter.string(fromByteCount: Int64(speed), countStyle: .file) + "/s"
    }

    static func isPaused(bundleID: String) -> Bool
    {
        UserDefaults.standard.bool(forKey: "xix.dl.paused.\(bundleID)")
    }

    /// 已下/总量（下载中心与源列表读，进度不归零的依据）。
    static func bytes(bundleID: String) -> (written: Int64, total: Int64)
    {
        let d = UserDefaults.standard
        return (Int64(d.double(forKey: "xix.dl.written.\(bundleID)")),
                Int64(d.double(forKey: "xix.dl.total.\(bundleID)")))
    }

    static func isActive(bundleID: String) -> Bool
    {
        shared.lock.lock(); defer { shared.lock.unlock() }
        return shared.jobs[bundleID] != nil
    }

    func pause(bundleID: String)
    {
        lock.lock(); let job = jobs[bundleID]; lock.unlock()
        job?.tasks.forEach { $0.suspend() }
        UserDefaults.standard.set(true, forKey: "xix.dl.paused.\(bundleID)")
    }

    func resume(bundleID: String)
    {
        lock.lock(); let job = jobs[bundleID]; lock.unlock()
        job?.tasks.forEach { $0.resume() }
        UserDefaults.standard.set(false, forKey: "xix.dl.paused.\(bundleID)")
    }

    func cancel(bundleID: String)
    {
        lock.lock(); let job = jobs[bundleID]; lock.unlock()
        job?.tasks.forEach { $0.cancel() }
        UserDefaults.standard.removeObject(forKey: "xix.dl.paused.\(bundleID)")
        UserDefaults.standard.removeObject(forKey: "xix.dl.speed.\(bundleID)")
    }

    // MARK: 候选镜像
    static func candidates(for url: URL) -> [URL]
    {
        let host = url.host ?? ""
        let githubHosts = ["github.com", "raw.githubusercontent.com", "objects.githubusercontent.com", "release-assets.githubusercontent.com"]
        guard githubHosts.contains(host) else { return [url] }
        let prefixes = [
            "https://gh-proxy.com/",
            "https://ghproxy.com/",
            "https://mirror.ghproxy.com/",
            "https://ghps.cc/",
            "https://gh.llkk.cc/",
            "https://ghproxy.net/",
        ]
        var result = prefixes.compactMap { URL(string: $0 + url.absoluteString) }
        result.append(url)
        return result
    }

    private func probe(_ url: URL) async -> (time: Double, size: Int64, ranges: Bool)?
    {
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.httpMethod = "HEAD"
        let start = CFAbsoluteTimeGetCurrent()
        do
        {
            let (_, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
            let size = http.expectedContentLength
            let ranges = (http.value(forHTTPHeaderField: "Accept-Ranges") ?? "").lowercased().contains("bytes")
            return (CFAbsoluteTimeGetCurrent() - start, size, ranges)
        }
        catch { return nil }
    }

    func download(url: URL, bundleID: String, progress: Progress) async throws -> URL
    {
        let candidates = Self.candidates(for: url)
        var ordered = candidates
        var probedSize: Int64 = 0
        var probedRanges = false
        if candidates.count > 1
        {
            let results = await withTaskGroup(of: (URL, (time: Double, size: Int64, ranges: Bool)?).self) { group in
                for candidate in candidates { group.addTask { (candidate, await self.probe(candidate)) } }
                var collected: [(URL, (time: Double, size: Int64, ranges: Bool)?)] = []
                for await item in group { collected.append(item) }
                return collected
            }
            let alive = results.filter { $0.1 != nil }.sorted { ($0.1?.time ?? 99) < ($1.1?.time ?? 99) }
            if let best = alive.first
            {
                ordered = alive.map { $0.0 }
                if !ordered.contains(url) { ordered.append(url) }
                probedSize = best.1?.size ?? 0
                probedRanges = best.1?.ranges ?? false
                debugLog("[XixDL] fastest \(best.0.host ?? "") \(String(format: "%.2f", best.1?.time ?? 0))s size=\(probedSize) ranges=\(probedRanges)")
            }
        }
        else if let single = await probe(url)
        {
            probedSize = single.size
            probedRanges = single.ranges
        }

        var fnv: UInt64 = 1469598103934665603
        for byte in url.absoluteString.utf8 { fnv = (fnv ^ UInt64(byte)) &* 1099511628211 }
        let key = "\(bundleID)-\(String(fnv, radix: 16))"
        return try await withCheckedThrowingContinuation { continuation in
            let job = Job(bundleID: bundleID, key: key, candidates: ordered)
            job.totalSize = probedSize
            job.progress = progress
            job.completion = { continuation.resume(with: $0) }
            lock.lock(); jobs[bundleID] = job; lock.unlock()
            UserDefaults.standard.set(false, forKey: "xix.dl.paused.\(bundleID)")
            startCandidate(job, ranges: probedRanges)
        }
    }

    private func directory(for job: Job) -> URL
    {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("XixDownloads/\(job.key)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func startCandidate(_ job: Job, ranges: Bool)
    {
        guard job.candidateIndex < job.candidates.count else
        {
            finish(job, with: .failure(URLError(.cannotLoadFromNetwork)))
            return
        }
        let url = job.candidates[job.candidateIndex]
        let dir = directory(for: job)
        let useChunks = ranges && job.totalSize > 32 * 1024 * 1024
        job.chunkCount = useChunks ? 4 : 1
        job.chunkSizes = []
        job.chunkWritten = []
        job.chunkBase = []
        job.tasks = []
        job.remaining = 0

        for index in 0..<job.chunkCount
        {
            let start = useChunks ? job.totalSize * Int64(index) / Int64(job.chunkCount) : 0
            let end = useChunks ? job.totalSize * Int64(index + 1) / Int64(job.chunkCount) - 1 : job.totalSize - 1
            let expected = useChunks ? end - start + 1 : job.totalSize
            job.chunkSizes.append(expected)
            let partURL = dir.appendingPathComponent("part\(index)")
            let existing = (try? FileManager.default.attributesOfItem(atPath: partURL.path)[.size] as? NSNumber)?.int64Value ?? 0
            if useChunks, existing == expected, expected > 0
            {
                job.chunkWritten.append(expected)
                job.chunkBase.append(expected)
                continue
            }
            // 分片半成品接着下：Range 从已有字节续，不整片重来。
            let base = (useChunks && existing > 0 && existing < expected) ? existing : 0
            job.chunkWritten.append(base)
            job.chunkBase.append(base)
            job.remaining += 1

            var request = URLRequest(url: url)
            if useChunks { request.setValue("bytes=\(start + base)-\(end)", forHTTPHeaderField: "Range") }
            let task: URLSessionDownloadTask
            if !useChunks, let resumeData = try? Data(contentsOf: dir.appendingPathComponent("resume.data")), !resumeData.isEmpty
            {
                task = session.downloadTask(withResumeData: resumeData)
            }
            else
            {
                task = session.downloadTask(with: request)
            }
            task.taskDescription = "\(job.bundleID)|\(index)"
            job.tasks.append(task)
            lock.lock(); taskJob[task.taskIdentifier] = job.bundleID; lock.unlock()
            task.resume()
        }
        if job.remaining == 0 { merge(job) }
    }

    private func merge(_ job: Job)
    {
        let dir = directory(for: job)
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".ipa")
        do
        {
            FileManager.default.createFile(atPath: output.path, contents: nil)
            let handle = try FileHandle(forWritingTo: output)
            for index in 0..<job.chunkCount
            {
                let part = dir.appendingPathComponent("part\(index)")
                let data = try Data(contentsOf: part)
                handle.write(data)
            }
            try handle.close()
            try? FileManager.default.removeItem(at: dir)
            finish(job, with: .success(output))
        }
        catch
        {
            finish(job, with: .failure(error))
        }
    }

    private func finish(_ job: Job, with result: Result<URL, Error>)
    {
        lock.lock()
        guard !job.finished else { lock.unlock(); return }
        job.finished = true
        jobs.removeValue(forKey: job.bundleID)
        lock.unlock()
        UserDefaults.standard.removeObject(forKey: "xix.dl.speed.\(job.bundleID)")
        UserDefaults.standard.removeObject(forKey: "xix.dl.paused.\(job.bundleID)")
        job.completion?(result)
        job.completion = nil
    }

    private func failCandidate(_ job: Job, error: Error)
    {
        job.tasks.forEach { $0.cancel() }
        job.candidateIndex += 1
        if job.candidateIndex < job.candidates.count
        {
            debugLog("[XixDL] candidate failed (\(error.localizedDescription)), fallback \(job.candidateIndex)")
            startCandidate(job, ranges: false)
        }
        else
        {
            finish(job, with: .failure(error))
        }
    }

    // MARK: URLSessionDownloadDelegate
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64)
    {
        guard let description = downloadTask.taskDescription,
              let bundleID = description.split(separator: "|").first.map(String.init),
              let index = description.split(separator: "|").last.flatMap({ Int($0) })
        else { return }
        lock.lock()
        guard let job = jobs[bundleID], index < job.chunkWritten.count else { lock.unlock(); return }
        let base = index < job.chunkBase.count ? job.chunkBase[index] : 0
        job.chunkWritten[index] = max(job.chunkWritten[index], base + totalBytesWritten)
        let rawWritten = job.chunkWritten.reduce(0, +)
        job.maxWritten = max(job.maxWritten, rawWritten)
        let written = job.maxWritten
        let total = job.totalSize > 0 ? job.totalSize : totalBytesExpectedToWrite
        let now = CFAbsoluteTimeGetCurrent()
        let elapsed = now - job.lastTime
        if elapsed >= 0.5
        {
            let instant = Double(max(written - job.lastBytes, 0)) / elapsed
            job.speed = job.speed == 0 ? instant : job.speed * 0.6 + instant * 0.4
            job.lastBytes = written
            job.lastTime = now
            UserDefaults.standard.set(job.speed, forKey: "xix.dl.speed.\(bundleID)")
        }
        if total > 0
        {
            job.progress?.completedUnitCount = max(job.progress?.completedUnitCount ?? 0,
                Int64(Double(min(written, total)) / Double(total) * 75.0))
            UserDefaults.standard.set(Double(min(written, total)), forKey: "xix.dl.written.\(bundleID)")
            UserDefaults.standard.set(Double(total), forKey: "xix.dl.total.\(bundleID)")
        }
        lock.unlock()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL)
    {
        guard let description = downloadTask.taskDescription,
              let bundleID = description.split(separator: "|").first.map(String.init),
              let index = description.split(separator: "|").last.flatMap({ Int($0) })
        else { return }
        lock.lock(); let job = jobs[bundleID]; lock.unlock()
        guard let job, !job.finished else { return }

        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode)
        {
            failCandidate(job, error: URLError(.badServerResponse))
            return
        }
        // 分片必须拿到 206，否则镜像忽略了 Range，整片作废回退单连接。
        if job.chunkCount > 1, let http = downloadTask.response as? HTTPURLResponse, http.statusCode != 206
        {
            try? FileManager.default.removeItem(at: directory(for: job))
            job.candidateIndex += 1
            startCandidate(job, ranges: false)
            return
        }
        let partURL = directory(for: job).appendingPathComponent("part\(index)")
        do
        {
            let base = index < job.chunkBase.count ? job.chunkBase[index] : 0
            if base > 0, FileManager.default.fileExists(atPath: partURL.path)
            {
                // 续传分片：新数据追加到已有半成品后面。
                let handle = try FileHandle(forWritingTo: partURL)
                try handle.seekToEnd()
                handle.write(try Data(contentsOf: location))
                try handle.close()
            }
            else
            {
                try? FileManager.default.removeItem(at: partURL)
                try FileManager.default.moveItem(at: location, to: partURL)
            }
        }
        catch
        {
            failCandidate(job, error: error)
            return
        }
        lock.lock()
        job.remaining -= 1
        let remaining = job.remaining
        lock.unlock()
        if remaining <= 0 { merge(job) }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession)
    {
        DispatchQueue.main.async { [weak self] in
            self?.backgroundCompletionHandler?()
            self?.backgroundCompletionHandler = nil
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?)
    {
        guard let error else { return }
        let nsError = error as NSError
        guard let description = task.taskDescription,
              let bundleID = description.split(separator: "|").first.map(String.init)
        else { return }
        lock.lock(); let job = jobs[bundleID]; lock.unlock()
        guard let job, !job.finished else { return }
        if nsError.code == NSURLErrorCancelled
        {
            // 保存断点数据，下次接着下。
            if let resumeData = nsError.userInfo[NSURLSessionDownloadTaskResumeData] as? Data
            {
                try? resumeData.write(to: directory(for: job).appendingPathComponent("resume.data"))
            }
            // 其它分片还在跑时不结束；全取消了才回调，避免任务挂死。
            if job.tasks.allSatisfy({ $0.state == .completed || $0.state == .canceling })
            {
                finish(job, with: .failure(URLError(.cancelled)))
            }
            return
        }
        failCandidate(job, error: error)
    }
}
