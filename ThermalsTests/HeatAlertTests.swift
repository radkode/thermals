import Foundation
import Testing
import UserNotifications
@testable import Thermals

struct HeatAlertTriggerTests {
    /// Feeds readings every `step` seconds from `from`, returning the offsets at which the trigger fired.
    private func run(
        _ trigger: inout HeatAlertTrigger,
        celsius: Double?,
        state: ProcessInfo.ThermalState = .nominal,
        from: TimeInterval,
        to: TimeInterval,
        step: TimeInterval = 6
    ) -> [TimeInterval] {
        stride(from: from, through: to, by: step).filter {
            trigger.observe(celsius: celsius, thermalState: state, at: $0)
        }
    }

    @Test func staysQuietBelowEightyFive() {
        var trigger = HeatAlertTrigger()
        #expect(run(&trigger, celsius: 84.4, state: .fair, from: 0, to: 300).isEmpty)
    }

    @Test func firesOnceEightyFiveHasHeldForThirtySeconds() {
        var trigger = HeatAlertTrigger()
        #expect(run(&trigger, celsius: 85, from: 0, to: 120) == [30])
    }

    @Test func eligibilityUsesRoundedCelsiusEvenWhenFahrenheitLooksTheSame() {
        for (celsius, fires) in [(84.49, false), (84.5, true), (84.51, true), (84.6, true)] {
            var trigger = HeatAlertTrigger()
            #expect(Format.temperature(celsius, unit: .fahrenheit) == "184°F")
            #expect(run(&trigger, celsius: celsius, state: .nominal, from: 0, to: 30) == (fires ? [30.0] : []))
        }
    }

    @Test func aSpikeShorterThanTheSustainWindowStaysQuiet() {
        var trigger = HeatAlertTrigger()
        #expect(run(&trigger, celsius: 95, from: 0, to: 24).isEmpty)
        #expect(run(&trigger, celsius: 70, from: 30, to: 60).isEmpty)
        #expect(run(&trigger, celsius: 95, from: 66, to: 90).isEmpty)
    }

    @Test func seriousPressureAlertsWithoutBurnTemperature() {
        var trigger = HeatAlertTrigger()
        #expect(run(&trigger, celsius: 82, state: .serious, from: 0, to: 60) == [30])
    }

    @Test func coolingOnlyToHotDoesNotStartANewEpisode() {
        var trigger = HeatAlertTrigger()
        #expect(run(&trigger, celsius: 94, from: 0, to: 60) == [30])
        #expect(run(&trigger, celsius: 80, from: 66, to: 600).isEmpty)
        #expect(run(&trigger, celsius: 94, from: 606, to: 1200).isEmpty)
    }

    @Test func coolingBelowHotRearmsAfterTheCooldown() {
        var trigger = HeatAlertTrigger()
        #expect(run(&trigger, celsius: 94, from: 0, to: 60) == [30])
        #expect(run(&trigger, celsius: 60, from: 66, to: 120).isEmpty)
        // Re-armed, but inside ten minutes of the first alert: held until the cooldown passes.
        #expect(run(&trigger, celsius: 94, from: 126, to: 700) == [630])
    }

    @Test func aSleepGapDoesNotCountAsSustainedHeat() {
        var trigger = HeatAlertTrigger()
        #expect(run(&trigger, celsius: 94, from: 0, to: 24).isEmpty)
        #expect(run(&trigger, celsius: 94, from: 3600, to: 3624).isEmpty)
        #expect(run(&trigger, celsius: 94, from: 3630, to: 3660) == [3630])
    }

    @Test func noReadingAndNominalPressureNeverAlerts() {
        var trigger = HeatAlertTrigger()
        #expect(run(&trigger, celsius: nil, from: 0, to: 300).isEmpty)
    }

    @Test func aMissingReadingDoesNotRearmAMeasuredHotEpisode() {
        var trigger = HeatAlertTrigger()
        #expect(run(&trigger, celsius: 95, from: 0, to: 624) == [30])
        #expect(run(&trigger, celsius: nil, from: 630, to: 630).isEmpty)
        #expect(run(&trigger, celsius: 95, from: 636, to: 696).isEmpty)
        #expect(run(&trigger, celsius: 70, from: 702, to: 702).isEmpty)
        #expect(run(&trigger, celsius: 95, from: 708, to: 744) == [738])
    }

    @Test func recoveryCanRearmPressureOnlyAlertsWithoutATemperatureSensor() {
        var trigger = HeatAlertTrigger()
        #expect(run(&trigger, celsius: nil, state: .serious, from: 0, to: 624) == [30])
        #expect(run(&trigger, celsius: nil, from: 630, to: 630).isEmpty)
        #expect(run(&trigger, celsius: nil, state: .critical, from: 636, to: 696) == [666])
    }

    @Test func aShortSleepRestartsSustainUsingObservationTime() {
        var trigger = HeatAlertTrigger()
        #expect(run(&trigger, celsius: 95, from: 0, to: 24).isEmpty)
        let wokeAlert = trigger.observe(celsius: 95, thermalState: .nominal, at: 30, interrupted: true)
        #expect(!wokeAlert)
        #expect(run(&trigger, celsius: 95, from: 36, to: 66) == [60])
    }
}

struct HeatAlertMessageTests {
    @MainActor @Test func cooldownChecksAccessAndDescribesTheObservedRecovery() throws {
        for access in [NotificationAccess.checking, .notRequested, .denied] {
            #expect(HeatAlerts.cooldownRequest(access: access, unit: .celsius) == nil)
        }
        for (unit, threshold) in [(TemperatureUnit.celsius, "75°C"), (.fahrenheit, "167°F")] {
            let request = try #require(HeatAlerts.cooldownRequest(access: .allowed, unit: unit))
            #expect(request.identifier != HeatAlerts.notificationID)
            #expect(request.trigger == nil)
            #expect(request.content.title == "Your Mac has cooled down")
            #expect(request.content.body == "Temperature stayed below \(threshold) for 30 seconds without serious or critical thermal pressure.")
        }
    }

    @Test func fallbackTemperatureIsLabeled() {
        let body = HeatAlertMessage.body(celsius: 86, unit: .celsius, thermalState: .nominal, culprit: nil, source: .pmuFallback)
        #expect(body == "PMU temperature 86°.")
    }

    @Test func namesTheTemperatureAndTheBusiestProcess() {
        let body = HeatAlertMessage.body(celsius: 94.4, unit: .celsius, thermalState: .fair, culprit: ProcessLoad(name: "Xcode", percent: 340.2))
        #expect(body == "CPU 94°. Xcode is using the most CPU (340%).")
    }

    @Test func saysWhenMacOSIsThrottling() {
        let body = HeatAlertMessage.body(celsius: 86, unit: .fahrenheit, thermalState: .serious, culprit: nil)
        #expect(body == "CPU 187°, and macOS is slowing your Mac down to cool it off.")
    }

    @Test func throttlingWithoutATemperatureReading() {
        let body = HeatAlertMessage.body(celsius: nil, unit: .celsius, thermalState: .critical, culprit: ProcessLoad(name: "ffmpeg", percent: 780))
        #expect(body == "macOS is slowing your Mac down to cool it off. ffmpeg is using the most CPU (780%).")
    }
}
