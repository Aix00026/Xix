#if os(iOS)
//
//  LocationSimulationViewController.swift
//  openSSS
//
//  The Virtual Location tab. The simulated position is system-wide (Maps
//  and every app read it from locationd). It is delivered by the on-device
//  direct connection (the app drives the device's DVT location simulation
//  service itself, no Mac involved) when its prerequisites are met, and
//  falls back to the Mac helper (tools/location-helper) otherwise.
//  Coordinates can be typed in, picked from presets, dropped as a pin on
//  the embedded map, or found through address search; every path fills
//  the same coordinate fields and starts through the same flow.
//  Needs proper testing on a real device: on-device simulation and the
//  helper fallback, tap-to-pin, and the pin surviving cell reuse.
//
//  Copyright © 2026 openSSS Contributors. All rights reserved.
//

import MapKit
import UIKit
import UniformTypeIdentifiers

final class LocationSimulationViewController: UIViewController
{
    private enum Section: Int, CaseIterable
    {
        case prerequisites
        case status
        case coordinates
        case map
        case route
        case presets
        case control
        case helper

        var title: String
        {
            switch self
            {
            case .prerequisites: return NSLocalizedString("Prerequisites", comment: "")
            case .status: return NSLocalizedString("Current Status", comment: "")
            case .coordinates: return NSLocalizedString("Coordinates", comment: "")
            case .map: return NSLocalizedString("Map", comment: "")
            case .route: return "路线模拟"
            case .presets: return NSLocalizedString("Preset Locations", comment: "")
            case .control: return NSLocalizedString("Virtual Location", comment: "")
            case .helper: return NSLocalizedString("Location Helper", comment: "")
            }
        }

        var footer: String?
        {
            switch self
            {
            case .prerequisites:
                return NSLocalizedString("On-device simulation needs Developer Mode on, a wireless pairing file, and the idevice gateway backend. When any of these is missing, the Mac helper is used instead (set its address below).", comment: "")
            case .status:
                return NSLocalizedString("The simulated location is delivered by the on-device direct connection (Apple's DVT developer service) or by the location-helper on your Mac, and applies system-wide. Stop and restore the real location when you are done.", comment: "")
            case .coordinates:
                return NSLocalizedString("Coordinates are WGS-84. Places inside China may appear offset by a few hundred meters in Apple Maps (GCJ-02 coordinate difference); this is normal.", comment: "")
            case .map:
                return "点按地图或拖动大头针选点，再开始模拟。"
            case .route:
                return "选好起点终点和速度后开始，位置会沿路线移动；也可以导入 GPX 轨迹按轨迹走。开始模拟会自动开启回环隧道，停止时自动关闭。"
            case .presets:
                return nil
            case .control:
                return NSLocalizedString("Keep the app in the foreground while simulating; the simulation may stop after the app has been in the background for a while.", comment: "")
            case .helper:
                return NSLocalizedString("Fallback route: run tools/location-helper on your Mac (see the repository README), keep the phone and the Mac on the same local network, and enter the Mac's local IP address and port here. On-device direct connection is preferred when available.", comment: "")
            }
        }
    }

    private enum PrerequisiteRow: Int, CaseIterable { case developerMode, pairingFile, backend }
    private enum StatusRow: Int, CaseIterable { case simulation, transport, helper, lastConfirmed }
    private enum CoordinateRow: Int, CaseIterable { case latitude, longitude }
    private enum MapRow: Int, CaseIterable { case search, map }
    private enum RouteRow: Int, CaseIterable { case startPoint, endPoint, mode, speed, startRoute, stopRoute, importGPX }
    private enum RouteMode: String, CaseIterable
    {
        case walking = "步行"
        case cycling = "骑行"
        case driving = "驾车"
        var defaultSpeedKmh: Double
        {
            switch self { case .walking: return 5; case .cycling: return 15; case .driving: return 40 }
        }
        var transportType: MKDirectionsTransportType
        {
            // MapKit 没有骑行路线，骑行借用驾车路线按骑行速度走。
            switch self { case .walking: return .walking; case .cycling, .driving: return .automobile }
        }
    }
    private enum ControlRow: Int, CaseIterable { case start, stop }
    private enum HelperRow: Int, CaseIterable { case address, test }

    private var latitudeText: String
    private var longitudeText: String
    private var status: LocationSimulationStatus?
    private var prerequisites: LocationPrerequisites?
    /// Last explicit helper test result (nil = never tested). Only the
    /// Test Connection action sets this — a status refresh probes both
    /// transports, so it cannot say anything about the helper alone.
    private var helperReachable: Bool?
    private var isWorking = false
    /// Display name of the place last picked from the map or search, if any.
    private var pickedPlaceName: String?
    private var routeStart: SimulatedLocation?
    private var routeEnd: SimulatedLocation?
    private var routeMode: RouteMode = .walking
    private var routeSpeedKmh: Double = 5
    private var routeTask: Task<Void, Never>?
    private var isRouteRunning = false
    /// The visible map cell, so coordinate edits elsewhere can move the pin.
    private weak var mapCell: MapPickerCell?
    /// Foreground re-verification: returning to the app re-checks the
    /// simulation with the device (viewWillAppear does not fire on a
    /// foreground return, since the view never disappeared).
    private var foregroundObserver: NSObjectProtocol?

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()

    private lazy var tableView: UITableView = {
        let tableView = UITableView(frame: .zero, style: .insetGrouped)
        tableView.backgroundColor = ShellTheme.background
        tableView.separatorColor = ShellTheme.separator
        tableView.register(SettingRowCell.self, forCellReuseIdentifier: SettingRowCell.reuseIdentifier)
        tableView.register(CoordinateInputCell.self, forCellReuseIdentifier: CoordinateInputCell.reuseIdentifier)
        tableView.register(MapPickerCell.self, forCellReuseIdentifier: MapPickerCell.reuseIdentifier)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.sectionHeaderTopPadding = 0
        tableView.keyboardDismissMode = .onDrag
        tableView.translatesAutoresizingMaskIntoConstraints = false
        return tableView
    }()

    private lazy var spinnerItem: UIBarButtonItem = {
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        return UIBarButtonItem(customView: spinner)
    }()

    init()
    {
        let lastLocation = LocationSimulationManager.shared.lastLocation
        self.latitudeText = lastLocation.map { String($0.latitude) } ?? ""
        self.longitudeText = lastLocation.map { String($0.longitude) } ?? ""
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder)
    {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad()
    {
        super.viewDidLoad()
        view.backgroundColor = ShellTheme.background

        navigationItem.title = NSLocalizedString("Virtual Location", comment: "")
        navigationItem.largeTitleDisplayMode = .always
        navigationItem.backButtonDisplayMode = .minimal

        view.addSubview(tableView)

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.refreshStatus(verify: true)
        }
    }

    deinit
    {
        if let foregroundObserver
        {
            NotificationCenter.default.removeObserver(foregroundObserver)
        }
    }

    override func viewWillAppear(_ animated: Bool)
    {
        super.viewWillAppear(animated)
        refreshStatus(verify: true)
    }

    override var preferredStatusBarStyle: UIStatusBarStyle
    {
        return shellPreferredStatusBarStyle
    }

    // MARK: - Values

    private var statusText: String
    {
        guard let status else
        {
            return NSLocalizedString("Not Tested", comment: "")
        }
        if status.active, let location = status.location
        {
            // Active locally but never confirmed with the device (e.g. the
            // app was suspended and the DVT session dropped) is shown as
            // unverified rather than presented as a working simulation.
            if status.confirmedActive
            {
                return "\(NSLocalizedString("Simulating", comment: "")) · \(location.coordinateText)"
            }
            return "\(NSLocalizedString("Simulating (Unverified)", comment: "")) · \(location.coordinateText)"
        }
        if !status.connected
        {
            return NSLocalizedString("Connection Failed", comment: "")
        }
        return NSLocalizedString("Not Started", comment: "")
    }

    private var lastConfirmedText: String
    {
        guard let status, let lastConfirmedAt = status.lastConfirmedAt else
        {
            return NSLocalizedString("Never", comment: "")
        }
        return Self.timeFormatter.string(from: lastConfirmedAt)
    }

    private var helperText: String
    {
        guard let helperReachable else
        {
            return NSLocalizedString("Not Tested", comment: "")
        }
        return helperReachable
            ? NSLocalizedString("Connected", comment: "")
            : NSLocalizedString("Connection Failed", comment: "")
    }

    /// Which transport the simulation runs on (when active), else which one
    /// a new simulation would use: on-device when its prerequisites are
    /// met, the Mac helper otherwise.
    private var transportText: String
    {
        let manager = LocationSimulationManager.shared
        if status?.active == true
        {
            return manager.activeTransport.displayName
        }
        if manager.onDeviceAvailable
        {
            return NSLocalizedString("On-Device", comment: "")
        }
        if manager.helperConfigured
        {
            return NSLocalizedString("Mac Helper", comment: "")
        }
        return NSLocalizedString("Unavailable", comment: "")
    }

    private var developerModeText: String
    {
        guard let prerequisites, let developerMode = prerequisites.developerMode else
        {
            return NSLocalizedString("Unknown", comment: "")
        }
        return developerMode
            ? NSLocalizedString("Enabled", comment: "")
            : NSLocalizedString("Disabled", comment: "")
    }

    private var pairingFileText: String
    {
        guard let prerequisites else
        {
            return NSLocalizedString("Unknown", comment: "")
        }
        return prerequisites.hasRPPairingFile
            ? NSLocalizedString("Ready", comment: "")
            : NSLocalizedString("Not Paired", comment: "")
    }

    private var backendText: String
    {
        selectedGatewayBackendCache.rawValue
    }

    private var enteredLocation: SimulatedLocation?
    {
        guard let latitude = Double(latitudeText.trimmingCharacters(in: .whitespaces)),
              let longitude = Double(longitudeText.trimmingCharacters(in: .whitespaces)) else
        {
            return nil
        }
        let location = SimulatedLocation(latitude: latitude, longitude: longitude, name: nil)
        return location.isValid ? location : nil
    }

    /// Where the map centers when the screen opens: the coordinates already
    /// in the fields, else the last simulated location, else Yantai.
    private var initialCoordinate: CLLocationCoordinate2D
    {
        if let location = enteredLocation
        {
            return CLLocationCoordinate2D(latitude: location.latitude, longitude: location.longitude)
        }
        if let lastLocation = LocationSimulationManager.shared.lastLocation
        {
            return CLLocationCoordinate2D(latitude: lastLocation.latitude, longitude: lastLocation.longitude)
        }
        let fallback = LocationPresets.all.first ?? SimulatedLocation(latitude: 37.54469, longitude: 121.36857, name: nil)
        return CLLocationCoordinate2D(latitude: fallback.latitude, longitude: fallback.longitude)
    }

    /// Biases address-search results toward the area the map is showing.
    private var searchRegion: MKCoordinateRegion
    {
        MKCoordinateRegion(center: initialCoordinate,
                           latitudinalMeters: 50_000, longitudinalMeters: 50_000)
    }

    /// Fills the coordinate fields from a picked place (preset, map pin, or
    /// search result) and moves the map pin to it. Starting the simulation
    /// still goes through the same Start button as typed coordinates.
    private func locationPicked(_ location: SimulatedLocation)
    {
        latitudeText = String(location.latitude)
        longitudeText = String(location.longitude)
        pickedPlaceName = location.name
        tableView.reloadSections(IndexSet(integer: Section.coordinates.rawValue), with: .none)
        tableView.reloadRows(at: [IndexPath(row: MapRow.search.rawValue, section: Section.map.rawValue)], with: .none)
        mapCell?.showPin(at: CLLocationCoordinate2D(latitude: location.latitude, longitude: location.longitude),
                         title: location.name, centerMap: true, animated: true)
        ToastView(text: NSLocalizedString("Coordinates filled", comment: ""),
                  detailText: location.name.map { "\($0) · \(location.coordinateText)" } ?? location.coordinateText).show(in: self)
    }

    /// Moves the map pin to match the typed coordinates, without re-centering
    /// the map (re-centering on every keystroke would fight the user).
    private func syncMapPinToEnteredCoordinates()
    {
        guard let location = enteredLocation else { return }
        mapCell?.showPin(at: CLLocationCoordinate2D(latitude: location.latitude, longitude: location.longitude),
                         title: nil, centerMap: false, animated: false)
    }

    private func setWorking(_ working: Bool)
    {
        isWorking = working
        navigationItem.rightBarButtonItem = working ? spinnerItem : nil
    }

    // MARK: - Actions

    private func refreshStatus(verify: Bool = false)
    {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let manager = LocationSimulationManager.shared
            async let fetchedStatus = manager.refreshStatus(verify: verify)
            async let fetchedPrerequisites = manager.checkPrerequisites()
            let (status, prerequisites) = await (fetchedStatus, fetchedPrerequisites)
            self.status = status ?? manager.lastStatus
            self.prerequisites = prerequisites
            self.tableView.reloadData()
        }
    }

    private func startTapped()
    {
        guard !isWorking else { return }
        guard let location = enteredLocation else
        {
            ToastView(text: NSLocalizedString("Invalid coordinates", comment: ""), detailText: nil).show(in: self)
            return
        }
        view.endEditing(true)
        setWorking(true)
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.setWorking(false) }
            do
            {
                await self.setLoopbackEnabled(true)
                let transport = try await LocationSimulationManager.shared.setLocation(location)
                ToastView(text: NSLocalizedString("Location simulation started", comment: ""),
                          detailText: "\(location.coordinateText) · \(transport.displayName)").show(in: self)
            }
            catch
            {
                ToastView(error: error).show(in: self.view)
            }
            self.refreshStatus()
        }
    }

    private func stopTapped()
    {
        guard !isWorking else { return }
        view.endEditing(true)
        setWorking(true)
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.setWorking(false) }
            do
            {
                self.routeTask?.cancel()
                self.isRouteRunning = false
                try await LocationSimulationManager.shared.clearLocation()
                await self.setLoopbackEnabled(false)
                ToastView(text: NSLocalizedString("Location simulation stopped", comment: ""), detailText: nil).show(in: self)
            }
            catch
            {
                ToastView(error: error).show(in: self.view)
            }
            self.refreshStatus()
        }
    }

    // MARK: - 回环隧道自动开关

    /// 开始模拟自动开回环（本机回环模式 + 启动代理），停止自动关。
    private func setLoopbackEnabled(_ enabled: Bool) async
    {
        ConnectionConfig.shared.useLocalVPN = enabled
        if enabled
        {
            try? await startEMProxy()
            await bindConnectionConfig()
            await minimuxer.network.refreshEndpoint()
        }
        else
        {
            try? await stopEMProxy()
            await bindConnectionConfig()
        }
    }

    // MARK: - 路线模拟 / GPX

    private func routePointText(_ location: SimulatedLocation?) -> String
    {
        location?.coordinateText ?? "未设置"
    }

    private func pickRoutePoint(isStart: Bool)
    {
        let alert = UIAlertController(
            title: isStart ? "设置起点" : "设置终点",
            message: "输入经纬度（纬度,经度），或用上面单点定位的坐标。",
            preferredStyle: .alert)
        alert.addTextField { textField in
            textField.placeholder = "37.54469,121.36857"
            textField.keyboardType = .numbersAndPunctuation
            textField.autocapitalizationType = .none
            textField.autocorrectionType = .no
        }
        alert.addAction(UIAlertAction(title: "用当前坐标", style: .default) { [weak self] _ in
            guard let self, let location = self.enteredLocation else
            {
                if let self { ToastView(text: "先在上面填好坐标或在地图上选点", detailText: nil).show(in: self) }
                return
            }
            if isStart { self.routeStart = location } else { self.routeEnd = location }
            self.tableView.reloadSections(IndexSet(integer: Section.route.rawValue), with: .none)
        })
        alert.addAction(UIAlertAction(title: "确定", style: .default) { [weak self] _ in
            guard let self else { return }
            let text = alert.textFields?.first?.text ?? ""
            let parts = text.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard parts.count == 2 else
            {
                ToastView(text: "经纬度格式不对", detailText: "例：37.54469,121.36857").show(in: self)
                return
            }
            let location = SimulatedLocation(latitude: parts[0], longitude: parts[1], name: nil)
            guard location.isValid else
            {
                ToastView(text: "经纬度超出范围", detailText: nil).show(in: self)
                return
            }
            if isStart { self.routeStart = location } else { self.routeEnd = location }
            self.tableView.reloadSections(IndexSet(integer: Section.route.rawValue), with: .none)
        })
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        present(alert, animated: true)
    }

    private func pickRouteMode()
    {
        let alert = UIAlertController(title: "出行方式", message: nil, preferredStyle: .actionSheet)
        for mode in RouteMode.allCases
        {
            alert.addAction(UIAlertAction(title: mode.rawValue, style: .default) { [weak self] _ in
                guard let self else { return }
                self.routeMode = mode
                self.routeSpeedKmh = mode.defaultSpeedKmh
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                self.tableView.reloadSections(IndexSet(integer: Section.route.rawValue), with: .none)
            })
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        if let popover = alert.popoverPresentationController
        {
            popover.sourceView = view
            popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        }
        present(alert, animated: true)
    }

    private func pickRouteSpeed()
    {
        let alert = UIAlertController(title: "移动速度", message: "单位：公里/小时", preferredStyle: .alert)
        alert.addTextField { textField in
            textField.text = String(Int(self.routeSpeedKmh))
            textField.keyboardType = .decimalPad
        }
        alert.addAction(UIAlertAction(title: "确定", style: .default) { [weak self] _ in
            guard let self, let value = Double(alert.textFields?.first?.text ?? ""), value > 0, value <= 200 else
            {
                if let self { ToastView(text: "速度不对", detailText: "填 1 到 200 之间的数字").show(in: self) }
                return
            }
            self.routeSpeedKmh = value
            self.tableView.reloadSections(IndexSet(integer: Section.route.rawValue), with: .none)
        })
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        present(alert, animated: true)
    }

    private func startRouteTapped()
    {
        guard !isRouteRunning else { return }
        guard let start = routeStart ?? enteredLocation, let end = routeEnd else
        {
            ToastView(text: "先设置起点和终点", detailText: nil).show(in: self)
            return
        }
        routeStart = start
        setWorking(true)
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.setWorking(false) }
            let points = await self.routePoints(from: start, to: end)
            guard points.count >= 2 else
            {
                ToastView(text: "路线规划失败", detailText: "换个起终点或检查网络再试").show(in: self)
                return
            }
            self.runRoute(points: points)
        }
    }

    /// 用 MapKit 规划路线取折线点；规划不到就退回起终点直线。
    private func routePoints(from start: SimulatedLocation, to end: SimulatedLocation) async -> [SimulatedLocation]
    {
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: start.latitude, longitude: start.longitude)))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: end.latitude, longitude: end.longitude)))
        request.transportType = routeMode.transportType
        if let response = try? await MKDirections(request: request).calculate(),
           let route = response.routes.first
        {
            var coordinates = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: route.polyline.pointCount)
            route.polyline.getCoordinates(&coordinates, range: NSRange(location: 0, length: route.polyline.pointCount))
            let points = coordinates.map { SimulatedLocation(latitude: $0.latitude, longitude: $0.longitude, name: nil) }
            if points.count >= 2 { return points }
        }
        return [start, end]
    }

    /// 沿折线按速度推进，每秒把新位置发给现有定位服务。
    private func runRoute(points: [SimulatedLocation])
    {
        routeTask?.cancel()
        isRouteRunning = true
        tableView.reloadSections(IndexSet(integer: Section.route.rawValue), with: .none)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let speedMetersPerSecond = max(routeSpeedKmh, 0.1) * 1000 / 3600
        routeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.setLoopbackEnabled(true)
            ToastView(text: "路线模拟已开始", detailText: "\(self.routeMode.rawValue) · \(Int(self.routeSpeedKmh)) 公里/小时").show(in: self)
            var segment = 0
            var traveledInSegment: Double = 0
            while !Task.isCancelled, segment < points.count - 1
            {
                let from = points[segment]
                let to = points[segment + 1]
                let segmentLength = CLLocation(latitude: from.latitude, longitude: from.longitude)
                    .distance(from: CLLocation(latitude: to.latitude, longitude: to.longitude))
                if segmentLength < 0.5
                {
                    segment += 1
                    traveledInSegment = 0
                    continue
                }
                traveledInSegment += speedMetersPerSecond
                let fraction = min(traveledInSegment / segmentLength, 1)
                let current = SimulatedLocation(
                    latitude: from.latitude + (to.latitude - from.latitude) * fraction,
                    longitude: from.longitude + (to.longitude - from.longitude) * fraction,
                    name: nil)
                do
                {
                    _ = try await LocationSimulationManager.shared.setLocation(current)
                    self.latitudeText = String(current.latitude)
                    self.longitudeText = String(current.longitude)
                    self.mapCell?.showPin(at: CLLocationCoordinate2D(latitude: current.latitude, longitude: current.longitude),
                                          title: nil, centerMap: false, animated: true)
                }
                catch
                {
                    ToastView(error: error).show(in: self.view)
                    break
                }
                if fraction >= 1
                {
                    segment += 1
                    traveledInSegment = 0
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            if !Task.isCancelled
            {
                ToastView(text: "已到达终点", detailText: nil).show(in: self)
            }
            self.isRouteRunning = false
            self.tableView.reloadSections(IndexSet(integer: Section.route.rawValue), with: .none)
            self.refreshStatus()
        }
    }

    private func stopRouteTapped()
    {
        routeTask?.cancel()
        routeTask = nil
        isRouteRunning = false
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        Task { @MainActor [weak self] in
            guard let self else { return }
            try? await LocationSimulationManager.shared.clearLocation()
            await self.setLoopbackEnabled(false)
            ToastView(text: "路线模拟已停止", detailText: "已恢复真实位置，回环隧道已关闭").show(in: self)
            self.tableView.reloadSections(IndexSet(integer: Section.route.rawValue), with: .none)
            self.refreshStatus()
        }
    }

    private func importGPXTapped()
    {
        let types = [UTType(filenameExtension: "gpx"), .xml, .data].compactMap { $0 }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        present(picker, animated: true)
    }

    private func presetTapped(_ preset: SimulatedLocation)
    {
        view.endEditing(true)
        locationPicked(preset)
    }

    private func searchTapped()
    {
        view.endEditing(true)
        let searchViewController = LocationSearchViewController(region: searchRegion) { [weak self] location in
            self?.locationPicked(location)
        }
        navigationController?.pushViewController(searchViewController, animated: true)
    }

    private func addressTapped()
    {
        let manager = LocationSimulationManager.shared
        let alert = UIAlertController(
            title: NSLocalizedString("Helper Address", comment: ""),
            message: NSLocalizedString("Enter Helper Address", comment: ""),
            preferredStyle: .alert
        )
        alert.addTextField { textField in
            textField.text = manager.helperAddress
            textField.placeholder = "192.168.1.5:\(LocationSimulationManager.defaultHelperPort)"
            textField.keyboardType = .numbersAndPunctuation
            textField.autocapitalizationType = .none
            textField.autocorrectionType = .no
        }
        alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel))
        alert.addAction(UIAlertAction(title: NSLocalizedString("Save", comment: ""), style: .default) { [weak self] _ in
            let text = alert.textFields?.first?.text ?? ""
            manager.helperAddress = text.trimmingCharacters(in: .whitespacesAndNewlines)
            self?.refreshStatus()
        })
        present(alert, animated: true)
    }

    private func testConnectionTapped()
    {
        guard !isWorking else { return }
        setWorking(true)
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.setWorking(false) }
            do
            {
                let service = try LocationSimulationManager.shared.makeHelperService()
                let fetched = try await service.fetchStatus()
                self.status = fetched
                self.helperReachable = true
                ToastView(text: NSLocalizedString("Connected", comment: ""),
                          detailText: fetched.active
                            ? "\(NSLocalizedString("Simulating", comment: "")) · \(fetched.location?.coordinateText ?? "")"
                            : NSLocalizedString("Not Started", comment: "")).show(in: self)
            }
            catch
            {
                self.helperReachable = false
                ToastView(error: error).show(in: self.view)
            }
            self.tableView.reloadData()
        }
    }
}

// MARK: - UITableViewDataSource / Delegate

extension LocationSimulationViewController: UITableViewDataSource, UITableViewDelegate
{
    func numberOfSections(in tableView: UITableView) -> Int
    {
        return Section.allCases.count
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int
    {
        switch Section(rawValue: section)
        {
        case .prerequisites: return PrerequisiteRow.allCases.count
        case .status: return StatusRow.allCases.count
        case .coordinates: return CoordinateRow.allCases.count
        case .map: return MapRow.allCases.count
        case .route: return RouteRow.allCases.count
        case .presets: return LocationPresets.all.count
        case .control: return ControlRow.allCases.count
        case .helper: return HelperRow.allCases.count
        case .none: return 0
        }
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell
    {
        let rowCount = self.tableView(tableView, numberOfRowsInSection: indexPath.section)
        let position: ShellCardPosition
        if rowCount == 1 { position = .single }
        else if indexPath.row == 0 { position = .top }
        else if indexPath.row == rowCount - 1 { position = .bottom }
        else { position = .middle }

        if Section(rawValue: indexPath.section) == .coordinates
        {
            let cell = tableView.dequeueReusableCell(withIdentifier: CoordinateInputCell.reuseIdentifier, for: indexPath) as! CoordinateInputCell
            cell.configureCardBackground(position: position)
            switch CoordinateRow(rawValue: indexPath.row)
            {
            case .latitude:
                cell.configure(
                    title: NSLocalizedString("Latitude", comment: ""),
                    text: latitudeText, placeholder: "37.54469",
                    onTextChanged: { [weak self] text in
                        self?.latitudeText = text
                        self?.syncMapPinToEnteredCoordinates()
                    })
            case .longitude:
                cell.configure(
                    title: NSLocalizedString("Longitude", comment: ""),
                    text: longitudeText, placeholder: "121.36857",
                    onTextChanged: { [weak self] text in
                        self?.longitudeText = text
                        self?.syncMapPinToEnteredCoordinates()
                    })
            case .none:
                break
            }
            return cell
        }

        if Section(rawValue: indexPath.section) == .map, MapRow(rawValue: indexPath.row) == .map
        {
            let cell = tableView.dequeueReusableCell(withIdentifier: MapPickerCell.reuseIdentifier, for: indexPath) as! MapPickerCell
            cell.configureCardBackground(position: position)
            cell.configure(centerCoordinate: initialCoordinate,
                           pinCoordinate: enteredLocation.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) },
                           pinTitle: pickedPlaceName,
                           position: position) { [weak self] coordinate in
                // The pin's coordinate is used as-is (WGS-84). Inside China,
                // MapKit displays GCJ-02, so a dropped pin can be off by a
                // few hundred meters from the true WGS-84 spot — the same
                // offset the Coordinates footnote already warns about.
                self?.locationPicked(SimulatedLocation(latitude: coordinate.latitude,
                                                       longitude: coordinate.longitude, name: nil))
            }
            mapCell = cell
            return cell
        }

        let cell = tableView.dequeueReusableCell(withIdentifier: SettingRowCell.reuseIdentifier, for: indexPath) as! SettingRowCell
        cell.configureCardBackground(position: position)

        let accent = ShellTheme.accentColor

        switch Section(rawValue: indexPath.section)
        {
        case .prerequisites:
            switch PrerequisiteRow(rawValue: indexPath.row)
            {
            case .developerMode:
                cell.configureInfo(
                    iconSystemName: "hammer.fill", iconTint: accent,
                    title: NSLocalizedString("Developer Mode", comment: ""),
                    value: developerModeText)
            case .pairingFile:
                cell.configureInfo(
                    iconSystemName: "link", iconTint: accent,
                    title: NSLocalizedString("Pairing File", comment: ""),
                    value: pairingFileText)
            case .backend:
                cell.configureInfo(
                    iconSystemName: "cpu", iconTint: accent,
                    title: NSLocalizedString("Gateway Backend", comment: ""),
                    value: backendText)
            case .none:
                break
            }

        case .status:
            switch StatusRow(rawValue: indexPath.row)
            {
            case .simulation:
                cell.configureInfo(
                    iconSystemName: "location.fill", iconTint: accent,
                    title: NSLocalizedString("Current Status", comment: ""),
                    value: statusText)
            case .transport:
                cell.configureInfo(
                    iconSystemName: "network", iconTint: accent,
                    title: NSLocalizedString("Transport", comment: ""),
                    value: transportText)
            case .helper:
                cell.configureInfo(
                    iconSystemName: "server.rack", iconTint: accent,
                    title: NSLocalizedString("Location Helper", comment: ""),
                    value: helperText)
            case .lastConfirmed:
                cell.configureInfo(
                    iconSystemName: "checkmark.circle", iconTint: accent,
                    title: NSLocalizedString("Last Confirmed", comment: ""),
                    value: lastConfirmedText)
            case .none:
                break
            }

        case .map:
            cell.configure(
                iconSystemName: "magnifyingglass", iconTint: accent,
                title: NSLocalizedString("Search Address", comment: ""),
                value: pickedPlaceName)

        case .route:
            switch RouteRow(rawValue: indexPath.row)
            {
            case .startPoint:
                cell.configure(iconSystemName: "flag.fill", iconTint: accent,
                               title: "起点", value: routePointText(routeStart ?? enteredLocation))
            case .endPoint:
                cell.configure(iconSystemName: "flag.checkered", iconTint: accent,
                               title: "终点", value: routePointText(routeEnd))
            case .mode:
                cell.configure(iconSystemName: "figure.walk", iconTint: accent,
                               title: "出行方式", value: routeMode.rawValue)
            case .speed:
                cell.configure(iconSystemName: "speedometer", iconTint: accent,
                               title: "移动速度", value: "\(Int(routeSpeedKmh)) 公里/小时")
            case .startRoute:
                cell.configure(iconSystemName: "play.fill", iconTint: accent,
                               title: isRouteRunning ? "路线模拟进行中…" : "开始路线模拟")
            case .stopRoute:
                cell.configure(iconSystemName: "stop.fill", iconTint: ShellTheme.expiredRed,
                               title: "停止路线模拟")
            case .importGPX:
                cell.configure(iconSystemName: "square.and.arrow.down", iconTint: accent,
                               title: "导入 GPX 轨迹并开始")
            case .none:
                break
            }

        case .presets:
            let preset = LocationPresets.all[indexPath.row]
            cell.configureInfo(
                iconSystemName: "mappin", iconTint: accent,
                title: preset.name ?? preset.coordinateText,
                value: preset.coordinateText)

        case .control:
            switch ControlRow(rawValue: indexPath.row)
            {
            case .start:
                cell.configure(
                    iconSystemName: "play.fill", iconTint: accent,
                    title: NSLocalizedString("Start Simulation", comment: ""))
            case .stop:
                cell.configure(
                    iconSystemName: "stop.fill", iconTint: ShellTheme.expiredRed,
                    title: NSLocalizedString("Stop & Restore Real Location", comment: ""))
            case .none:
                break
            }

        case .helper:
            switch HelperRow(rawValue: indexPath.row)
            {
            case .address:
                let address = LocationSimulationManager.shared.helperAddress
                cell.configure(
                    iconSystemName: "desktopcomputer", iconTint: accent,
                    title: NSLocalizedString("Helper Address", comment: ""),
                    value: address.isEmpty ? NSLocalizedString("Not Set", comment: "") : address)
            case .test:
                cell.configure(
                    iconSystemName: "bolt", iconTint: accent,
                    title: NSLocalizedString("Test Connection", comment: ""))
            case .none:
                break
            }

        case .coordinates, .none:
            break
        }

        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath)
    {
        tableView.deselectRow(at: indexPath, animated: true)

        switch Section(rawValue: indexPath.section)
        {
        case .map:
            if MapRow(rawValue: indexPath.row) == .search
            {
                searchTapped()
            }
        case .route:
            switch RouteRow(rawValue: indexPath.row)
            {
            case .startPoint: pickRoutePoint(isStart: true)
            case .endPoint: pickRoutePoint(isStart: false)
            case .mode: pickRouteMode()
            case .speed: pickRouteSpeed()
            case .startRoute: startRouteTapped()
            case .stopRoute: stopRouteTapped()
            case .importGPX: importGPXTapped()
            case .none: break
            }
        case .presets:
            presetTapped(LocationPresets.all[indexPath.row])
        case .control:
            switch ControlRow(rawValue: indexPath.row)
            {
            case .start: startTapped()
            case .stop: stopTapped()
            case .none: break
            }
        case .helper:
            switch HelperRow(rawValue: indexPath.row)
            {
            case .address: addressTapped()
            case .test: testConnectionTapped()
            case .none: break
            }
        case .prerequisites, .status, .coordinates, .none:
            break
        }
    }

    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat
    {
        if Section(rawValue: indexPath.section) == .map, MapRow(rawValue: indexPath.row) == .map
        {
            return 280
        }
        return tableView.rowHeight
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView?
    {
        guard let section = Section(rawValue: section) else { return nil }

        let container = UIView()
        let label = UILabel()
        label.font = ShellTheme.sectionTitleFont
        label.textColor = ShellTheme.secondaryText
        label.text = section.title
        label.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(label)

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            label.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -6),
        ])

        return container
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat
    {
        return 40
    }

    func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String?
    {
        guard let section = Section(rawValue: section) else { return nil }
        return section.footer
    }
}

// MARK: - Coordinate input cell

/// One coordinate row: a title on the left, a decimal-pad text field on the
/// right, with a Done button above the keyboard.
private final class CoordinateInputCell: ShellCardCell
{
    static let reuseIdentifier = "CoordinateInputCell"

    private var onTextChanged: ((String) -> Void)?

    private let titleLabel: UILabel = {
        let label = UILabel()
        label.font = ShellTheme.rowTitleFont
        label.textColor = ShellTheme.primaryText
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private lazy var textField: UITextField = {
        let textField = UITextField()
        textField.font = ShellTheme.rowValueFont
        textField.textColor = ShellTheme.primaryText
        textField.textAlignment = .right
        textField.keyboardType = .decimalPad
        textField.autocapitalizationType = .none
        textField.autocorrectionType = .no
        textField.translatesAutoresizingMaskIntoConstraints = false
        textField.addTarget(self, action: #selector(textChanged), for: .editingChanged)

        let toolbar = UIToolbar()
        toolbar.sizeToFit()
        let done = UIBarButtonItem(
            title: NSLocalizedString("Done", comment: ""),
            style: .done, target: self, action: #selector(doneTapped))
        toolbar.items = [
            UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil),
            done,
        ]
        textField.inputAccessoryView = toolbar
        return textField
    }()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?)
    {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none

        contentView.addSubview(titleLabel)
        contentView.addSubview(textField)

        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            titleLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            titleLabel.topAnchor.constraint(greaterThanOrEqualTo: contentView.topAnchor, constant: 14),
            titleLabel.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -14),

            textField.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: 12),
            textField.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            textField.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            textField.widthAnchor.constraint(greaterThanOrEqualToConstant: 140),
        ])
    }

    override func prepareForReuse()
    {
        super.prepareForReuse()
        onTextChanged = nil
    }

    func configure(title: String, text: String?, placeholder: String, onTextChanged: @escaping (String) -> Void)
    {
        titleLabel.text = title
        textField.text = text
        textField.placeholder = placeholder
        self.onTextChanged = onTextChanged
    }

    @objc private func textChanged()
    {
        onTextChanged?(textField.text ?? "")
    }

    @objc private func doneTapped()
    {
        textField.resignFirstResponder()
    }
}

// MARK: - Map picker cell

/// One tall row holding an MKMapView: tap to drop a pin, which fills the
/// coordinate fields through the same path as a preset. The map centers on
/// the current/last-used coordinate the first time it appears, and is left
/// alone afterwards so table reloads never yank the user's view.
/// User location is deliberately not shown: it would need a location
/// permission prompt and an Info.plist usage string for no benefit here.
/// Needs proper testing on a real device: tap-to-pin, pan/zoom inside the
/// table row, and the pin surviving cell reuse while scrolling.
private final class MapPickerCell: ShellCardCell, MKMapViewDelegate
{
    static let reuseIdentifier = "MapPickerCell"

    private var onPinDropped: ((CLLocationCoordinate2D) -> Void)?
    private var hasSetInitialRegion = false
    private var pin: MKPointAnnotation?

    private lazy var mapView: MKMapView = {
        let mapView = MKMapView()
        mapView.mapType = .standard
        mapView.isRotateEnabled = false
        mapView.showsUserLocation = false
        mapView.layer.masksToBounds = true
        mapView.translatesAutoresizingMaskIntoConstraints = false

        let tap = UITapGestureRecognizer(target: self, action: #selector(mapTapped(_:)))
        mapView.addGestureRecognizer(tap)
        mapView.delegate = self
        return mapView
    }()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?)
    {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none

        contentView.addSubview(mapView)

        NSLayoutConstraint.activate([
            mapView.topAnchor.constraint(equalTo: contentView.topAnchor),
            mapView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            mapView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            mapView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])
    }

    override func prepareForReuse()
    {
        super.prepareForReuse()
        onPinDropped = nil
    }

    func configure(centerCoordinate: CLLocationCoordinate2D,
                   pinCoordinate: CLLocationCoordinate2D?,
                   pinTitle: String?,
                   position: ShellCardPosition,
                   onPinDropped: @escaping (CLLocationCoordinate2D) -> Void)
    {
        self.onPinDropped = onPinDropped

        let radius = ShellTheme.cardCornerRadius
        let corners: CACornerMask
        switch position
        {
        case .top:
            corners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        case .middle:
            corners = []
        case .bottom:
            corners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        case .single:
            corners = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        }
        mapView.layer.cornerRadius = corners.isEmpty ? 0 : radius
        mapView.layer.maskedCorners = corners

        if !hasSetInitialRegion
        {
            hasSetInitialRegion = true
            mapView.setRegion(MKCoordinateRegion(center: centerCoordinate,
                                                 latitudinalMeters: 50_000,
                                                 longitudinalMeters: 50_000),
                              animated: false)
        }
        if let pinCoordinate
        {
            showPin(at: pinCoordinate, title: pinTitle, centerMap: false, animated: false)
        }
    }

    /// Moves the (single) pin; optionally re-centers the map on it.
    func showPin(at coordinate: CLLocationCoordinate2D, title: String?, centerMap: Bool, animated: Bool)
    {
        if let pin
        {
            pin.coordinate = coordinate
            pin.title = title
        }
        else
        {
            let pin = MKPointAnnotation()
            pin.coordinate = coordinate
            pin.title = title
            mapView.addAnnotation(pin)
            self.pin = pin
        }
        if centerMap
        {
            mapView.setRegion(MKCoordinateRegion(center: coordinate,
                                                 latitudinalMeters: 50_000,
                                                 longitudinalMeters: 50_000),
                              animated: animated)
        }
    }

    func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView?
    {
        guard annotation is MKPointAnnotation else { return nil }
        let identifier = "XixLocationPin"
        let view = mapView.dequeueReusableAnnotationView(withIdentifier: identifier)
            ?? MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: identifier)
        view.annotation = annotation
        view.isDraggable = true
        view.canShowCallout = false
        return view
    }

    func mapView(_ mapView: MKMapView,
                 annotationView view: MKAnnotationView,
                 didChange newState: MKAnnotationView.DragState,
                 fromOldState oldState: MKAnnotationView.DragState)
    {
        // 拖动大头针选点：松手时把新坐标填回单点定位。
        guard newState == .ending || newState == .canceling,
              let coordinate = view.annotation?.coordinate,
              CLLocationCoordinate2DIsValid(coordinate) else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onPinDropped?(coordinate)
    }

    @objc private func mapTapped(_ gesture: UITapGestureRecognizer)
    {
        let point = gesture.location(in: mapView)
        let coordinate = mapView.convert(point, toCoordinateFrom: mapView)
        guard CLLocationCoordinate2DIsValid(coordinate) else { return }
        showPin(at: coordinate, title: nil, centerMap: false, animated: true)
        onPinDropped?(coordinate)
    }
}

// MARK: - Address search

/// Address search for the virtual-location screen: type to get
/// MKLocalSearchCompleter suggestions, tap one to resolve it to coordinates
/// via MKLocalSearch and hand it back to the main screen, which fills the
/// coordinate fields and the map pin. Needs proper testing on a real device:
/// the completer needs network, and suggestion quality varies by region
/// (in mainland China, results come from AutoNavi through Apple's service).
private final class LocationSearchViewController: UIViewController
{
    private let region: MKCoordinateRegion
    private let onSelect: (SimulatedLocation) -> Void

    private var completions: [MKLocalSearchCompletion] = []
    private var isSearching = false

    private lazy var searchBar: UISearchBar = {
        let searchBar = UISearchBar()
        searchBar.placeholder = NSLocalizedString("Search for a place or address", comment: "")
        searchBar.searchBarStyle = .minimal
        searchBar.delegate = self
        searchBar.translatesAutoresizingMaskIntoConstraints = false
        return searchBar
    }()

    private lazy var tableView: UITableView = {
        let tableView = UITableView(frame: .zero, style: .plain)
        tableView.backgroundColor = ShellTheme.background
        tableView.separatorColor = ShellTheme.separator
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "CompletionCell")
        tableView.dataSource = self
        tableView.delegate = self
        tableView.keyboardDismissMode = .onDrag
        tableView.translatesAutoresizingMaskIntoConstraints = false
        return tableView
    }()

    private lazy var emptyLabel: UILabel = {
        let label = UILabel()
        label.font = ShellTheme.rowValueFont
        label.textColor = ShellTheme.secondaryText
        label.textAlignment = .center
        label.text = NSLocalizedString("No Results", comment: "")
        label.isHidden = true
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private lazy var completer: MKLocalSearchCompleter = {
        let completer = MKLocalSearchCompleter()
        completer.delegate = self
        completer.region = region
        return completer
    }()

    init(region: MKCoordinateRegion, onSelect: @escaping (SimulatedLocation) -> Void)
    {
        self.region = region
        self.onSelect = onSelect
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder)
    {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad()
    {
        super.viewDidLoad()
        view.backgroundColor = ShellTheme.background

        navigationItem.title = NSLocalizedString("Search Address", comment: "")
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.backButtonDisplayMode = .minimal

        view.addSubview(searchBar)
        view.addSubview(tableView)
        view.addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            searchBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            searchBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            searchBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            tableView.topAnchor.constraint(equalTo: searchBar.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
    }

    override func viewDidAppear(_ animated: Bool)
    {
        super.viewDidAppear(animated)
        searchBar.becomeFirstResponder()
    }

    override var preferredStatusBarStyle: UIStatusBarStyle
    {
        return shellPreferredStatusBarStyle
    }

    private func updateEmptyState()
    {
        let hasQuery = !(searchBar.text ?? "").trimmingCharacters(in: .whitespaces).isEmpty
        emptyLabel.isHidden = !(hasQuery && completions.isEmpty)
    }

    private func resolve(_ completion: MKLocalSearchCompletion)
    {
        guard !isSearching else { return }
        isSearching = true
        view.endEditing(true)

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isSearching = false }
            do
            {
                let request = MKLocalSearch.Request()
                request.naturalLanguageQuery = [completion.title, completion.subtitle]
                    .filter { !$0.isEmpty }.joined(separator: " ")
                request.region = self.region
                let response = try await MKLocalSearch(request: request).start()
                guard let mapItem = response.mapItems.first else
                {
                    throw LocationSimulationError.invalidResponse
                }
                let coordinate = mapItem.placemark.coordinate
                let location = SimulatedLocation(latitude: coordinate.latitude,
                                                 longitude: coordinate.longitude,
                                                 name: mapItem.name ?? completion.title)
                guard location.isValid else
                {
                    throw LocationSimulationError.invalidCoordinates
                }
                self.onSelect(location)
                self.navigationController?.popViewController(animated: true)
            }
            catch
            {
                ToastView(text: NSLocalizedString("Place lookup failed", comment: ""),
                          detailText: error.localizedDescription).show(in: self)
            }
        }
    }
}

extension LocationSearchViewController: UISearchBarDelegate
{
    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String)
    {
        completer.queryFragment = searchText
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar)
    {
        searchBar.resignFirstResponder()
    }
}

extension LocationSearchViewController: MKLocalSearchCompleterDelegate
{
    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter)
    {
        completions = completer.results
        tableView.reloadData()
        updateEmptyState()
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error)
    {
        completions = []
        tableView.reloadData()
        updateEmptyState()
    }
}

extension LocationSearchViewController: UITableViewDataSource, UITableViewDelegate
{
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int
    {
        return completions.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell
    {
        let cell = tableView.dequeueReusableCell(withIdentifier: "CompletionCell", for: indexPath)
        let completion = completions[indexPath.row]

        var content = cell.defaultContentConfiguration()
        content.text = completion.title
        content.secondaryText = completion.subtitle
        content.textProperties.font = ShellTheme.rowTitleFont
        content.textProperties.color = ShellTheme.primaryText
        content.secondaryTextProperties.font = ShellTheme.rowValueFont
        content.secondaryTextProperties.color = ShellTheme.secondaryText
        cell.contentConfiguration = content
        cell.backgroundColor = .clear
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath)
    {
        tableView.deselectRow(at: indexPath, animated: true)
        resolve(completions[indexPath.row])
    }
}

// MARK: - GPX 导入

extension LocationSimulationViewController: UIDocumentPickerDelegate
{
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL])
    {
        guard let url = urls.first else { return }
        // asCopy 打开的是本机副本，不依赖 security-scoped 访问。
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else
        {
            ToastView(text: "GPX 文件读不了", detailText: nil).show(in: self)
            return
        }
        let points = XixGPXParser.parse(data: data)
        guard points.count >= 2 else
        {
            ToastView(text: "GPX 里没有轨迹点", detailText: "换一个带轨迹的 GPX 文件再试").show(in: self)
            return
        }
        routeStart = points.first
        routeEnd = points.last
        tableView.reloadSections(IndexSet(integer: Section.route.rawValue), with: .none)
        ToastView(text: "已导入 GPX 轨迹", detailText: "共 \(points.count) 个点，开始模拟").show(in: self)
        runRoute(points: points)
    }
}

/// 极简 GPX 解析：收集 trkpt / rtept / wpt 的 lat/lon。
private final class XixGPXParser: NSObject, XMLParserDelegate
{
    private var points: [SimulatedLocation] = []

    static func parse(data: Data) -> [SimulatedLocation]
    {
        let delegate = XixGPXParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.points
    }

    func parser(_ parser: XMLParser,
                didStartElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:])
    {
        guard ["trkpt", "rtept", "wpt"].contains(elementName),
              let lat = attributeDict["lat"].flatMap(Double.init),
              let lon = attributeDict["lon"].flatMap(Double.init) else { return }
        let location = SimulatedLocation(latitude: lat, longitude: lon, name: nil)
        if location.isValid { points.append(location) }
    }
}
#endif
