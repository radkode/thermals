/// Labels for raw IOKit sensor names. A table of names seen on real chips, never a guess: unknown names stay raw.
enum SensorLabels {
    private static let exact = [
        "gas gauge battery": "Battery",
        "NAND CH0 temp": "SSD",
    ]

    /// Numbered families: `prefix`, a number, then `suffix` becomes `label` and the same number.
    private static let numbered: [(prefix: String, suffix: String, label: String)] = [
        ("PMU tdie", "", "CPU die"),
        ("PMU tdev", "", "PMU dev"),
        ("NAND CH", " temp", "SSD ch"),
        ("SOC MTR Temp Sensor", "", "SoC"),
        ("PMGR SOC Die Temp Sensor", "", "SoC die"),
        ("pACC MTR Temp Sensor", "", "P-cores"),
        ("eACC MTR Temp Sensor", "", "E-cores"),
        ("GPU MTR Temp Sensor", "", "GPU"),
        ("ANE MTR Temp Sensor", "", "Neural Engine"),
        ("ISP MTR Temp Sensor", "", "Camera ISP"),
    ]

    /// The split-flap board's capitals.
    static func label(for name: String) -> String { known(name)?.uppercased() ?? name }

    static func title(for name: String) -> String { known(name) ?? name }

    private static func known(_ name: String) -> String? {
        if let label = exact[name] { return label }
        for family in numbered where name.count > family.prefix.count + family.suffix.count
            && name.hasPrefix(family.prefix) && name.hasSuffix(family.suffix) {
            let number = name.dropFirst(family.prefix.count).dropLast(family.suffix.count)
            if number.allSatisfy({ $0.isASCII && $0.isNumber }) { return "\(family.label) \(number)" }
        }
        return nil
    }
}
