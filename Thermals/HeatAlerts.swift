import AppKit
import Foundation
import UserNotifications

enum HeatAlertsSetting: String, PickerOption {
    case on, off

    var title: String {
        switch self {
        case .on: "ON"
        case .off: "OFF"
        }
    }
}

/// Decides when heat is worth a notification: `thresholdCelsius` or serious thermal pressure held for `sustain`, once per episode.
/// An episode ends only when the Mac cools below HOT, and alerts stay at least `cooldown` apart.
struct HeatAlertTrigger {
    /// Below BURN's 90°C: fan-cooled Macs rarely reach BURN even at full load.
    static let thresholdCelsius = 85.0
    static let sustain: TimeInterval = 30
    static let cooldown: TimeInterval = 600

    private var hotSince: TimeInterval?
    private var lastObserved: TimeInterval?
    private var lastAlert: TimeInterval?
    private var armed = true
    private var sawHotTemperature = false

    /// True when this reading should raise an alert.
    mutating func observe(celsius: Double?, thermalState: ProcessInfo.ThermalState, at now: TimeInterval,
                          interrupted: Bool = false) -> Bool {
        defer { lastObserved = now }
        let hot = celsius.map { $0.rounded() >= Self.thresholdCelsius } ?? false
        let throttled = thermalState == .serious || thermalState == .critical
        let hotBand = celsius.map { HeatLevel(celsius: $0.rounded()).band >= .hot }
        if interrupted || lastObserved.map({ !(0...Self.sustain).contains(now - $0) }) == true {
            hotSince = nil
            if armed { sawHotTemperature = false }
        }
        if hotBand == true, hot || throttled || !armed { sawHotTemperature = true }
        guard hot || throttled else {
            hotSince = nil
            if hotBand == false || (hotBand == nil && !sawHotTemperature) { armed = true }
            if armed { sawHotTemperature = false }
            return false
        }
        let since = hotSince ?? now
        hotSince = since
        guard armed,
              now - since >= Self.sustain,
              lastAlert.map({ now - $0 >= Self.cooldown }) ?? true
        else { return false }
        armed = false
        lastAlert = now
        return true
    }
}

enum HeatAlertMessage {
    static let title = "Your Mac is running hot"

    static func body(celsius: Double?, unit: TemperatureUnit, thermalState: ProcessInfo.ThermalState, culprit: ProcessLoad?,
                     source: TemperatureSource? = nil) -> String {
        let throttled = thermalState == .serious || thermalState == .critical
        let label = source == .pmuFallback ? TemperatureSource.pmuFallback.title : "CPU"
        let heat = switch (celsius, throttled) {
        case let (celsius?, true): "\(label) \(Format.degrees(celsius, unit: unit)), and macOS is slowing your Mac down to cool it off."
        case let (celsius?, false): "\(label) \(Format.degrees(celsius, unit: unit))."
        case (nil, _): "macOS is slowing your Mac down to cool it off."
        }
        guard let culprit else { return heat }
        return "\(heat) \(culprit.name) is using the most CPU (\(Int(culprit.percent.rounded()))%)."
    }
}

struct CooldownReminder {
    private(set) var episodeID: HeatEpisode.ID?

    @discardableResult
    mutating func arm(for id: HeatEpisode.ID, in episodes: HeatEpisodeRecorder) -> Bool {
        guard episodes.current?.id == id else { return false }
        episodeID = id
        return true
    }

    mutating func cancel() {
        episodeID = nil
    }

    mutating func observe(_ episodes: HeatEpisodeRecorder, fresh: Bool) -> Bool {
        guard let episodeID else { return false }
        if fresh, episodes.current?.id == episodeID { return false }
        cancel()
        guard fresh, episodes.current == nil, let completed = episodes.recent.first else { return false }
        return completed.id == episodeID && !completed.interrupted
    }
}

/// Sends a heat alert when the trigger fires, naming the process using the most CPU at that moment.
@MainActor
final class HeatAlerts {
    static let settingKey = "heatAlerts"
    static let notificationID = "heat"

    private var trigger = HeatAlertTrigger()
    private var sending = false
    private var cooldownDelivery: Task<Void, Never>?
    private let activitySampler: ActivitySampler

    init(activitySampler: ActivitySampler = ActivitySampler()) { self.activitySampler = activitySampler }

    private var temperatureUnit: TemperatureUnit {
        UserDefaults.standard.string(forKey: "temperatureUnit").flatMap(TemperatureUnit.init(rawValue:)) ?? .system
    }

    func observe(_ temperature: CPUTemperature?, thermalState: ProcessInfo.ThermalState, at seconds: TimeInterval,
                 interrupted: Bool) {
        if cooldownDelivery != nil, interrupted || !HeatEpisodeRecorder.isRecovering(celsius: temperature?.celsius, pressure: thermalState) {
            cancelCooldownDelivery()
        }
        guard trigger.observe(celsius: temperature?.celsius, thermalState: thermalState, at: seconds, interrupted: interrupted),
              UserDefaults.standard.string(forKey: Self.settingKey) != HeatAlertsSetting.off.rawValue
        else { return }
        send(temperature, thermalState: thermalState)
    }

    func cancelCooldownDelivery() {
        cooldownDelivery?.cancel()
        cooldownDelivery = nil
    }

    func sendCooldown() {
        cancelCooldownDelivery()
        cooldownDelivery = Task {
            let access = await NotificationAccess.current()
            guard !Task.isCancelled else { return }
            cooldownDelivery = nil
            guard let request = Self.cooldownRequest(access: access, unit: temperatureUnit) else { return }
            try? await UNUserNotificationCenter.current().add(request)
        }
    }

    static func cooldownRequest(access: NotificationAccess, unit: TemperatureUnit) -> UNNotificationRequest? {
        guard access == .allowed else { return nil }
        let threshold = Format.temperature(HeatEpisodeRecorder.recoveryCelsius, unit: unit)
        let duration = Int(HeatEpisodeRecorder.recoveryDuration)
        let content = UNMutableNotificationContent()
        content.title = "Your Mac has cooled down"
        content.body = "Temperature stayed below \(threshold) for \(duration) seconds without serious or critical thermal pressure."
        return UNNotificationRequest(identifier: "cooldown", content: content, trigger: nil)
    }

    func send(_ temperature: CPUTemperature?, thermalState: ProcessInfo.ThermalState) {
        guard !sending else { return }
        sending = true
        let unit = temperatureUnit
        Task {
            defer { sending = false }
            let culprit = await activitySampler.sample().process
            let center = UNUserNotificationCenter.current()
            // Permission is asked only once there is something to announce.
            guard (try? await center.requestAuthorization(options: [.alert])) == true,
                  UserDefaults.standard.string(forKey: Self.settingKey) != HeatAlertsSetting.off.rawValue
            else { return }
            let content = UNMutableNotificationContent()
            content.title = HeatAlertMessage.title
            content.body = HeatAlertMessage.body(celsius: temperature?.celsius, unit: unit, thermalState: thermalState,
                                                culprit: culprit, source: temperature?.source)
            try? await center.add(UNNotificationRequest(identifier: Self.notificationID, content: content, trigger: nil))
        }
    }
}

/// Requested alerts and macOS delivery authorization are separate states.
enum NotificationAccess: Equatable {
    case checking, notRequested, allowed, denied

    init(status: UNAuthorizationStatus, alertsEnabled: Bool) {
        switch status {
        case .notDetermined: self = .notRequested
        case .authorized, .provisional: self = alertsEnabled ? .allowed : .denied
        default: self = .denied
        }
    }

    @MainActor static func current() async -> NotificationAccess {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return NotificationAccess(status: settings.authorizationStatus, alertsEnabled: settings.alertSetting == .enabled)
    }

    @MainActor static func openSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
    }
}
