import Foundation

public struct InstalledApp: Equatable {
    public let name: String
    public let aliases: [String]
    public let bundleID: String

    public init(name: String, aliases: [String], bundleID: String) {
        self.name = name
        self.aliases = aliases
        self.bundleID = bundleID
    }
}

public enum InstalledApps {
    private static func localizedNames(for bundle: Bundle, fallback: String) -> [String] {
        var names: [String] = []
        func append(_ value: String?) {
            guard let value, !value.isEmpty, !names.contains(value) else { return }
            names.append(value)
        }

        let localized = bundle.localizedInfoDictionary ?? [:]
        append(localized["CFBundleDisplayName"] as? String)
        append(localized["CFBundleName"] as? String)

        let info = bundle.infoDictionary ?? [:]
        append(info["CFBundleDisplayName"] as? String)
        append(info["CFBundleName"] as? String)

        if let resources = bundle.resourceURL,
           let lprojURLs = try? FileManager.default.contentsOfDirectory(
               at: resources,
               includingPropertiesForKeys: nil,
               options: [.skipsHiddenFiles]
           ) {
            for lproj in lprojURLs where lproj.pathExtension == "lproj" {
                let stringsURL = lproj.appendingPathComponent("InfoPlist.strings")
                guard let strings = NSDictionary(contentsOf: stringsURL) as? [String: Any] else { continue }
                append(strings["CFBundleDisplayName"] as? String)
                append(strings["CFBundleName"] as? String)
            }
        }

        append(fallback)
        return names
    }

    public static func load() -> [InstalledApp] {
        let fileManager = FileManager.default
        let roots: [URL] = [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/Applications/Utilities"),
            URL(fileURLWithPath: "/System/Applications"),
            URL(fileURLWithPath: "/System/Applications/Utilities"),
            fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
        ]

        var seenBundleIDs = Set<String>()
        var apps: [InstalledApp] = []

        for root in roots {
            guard let contents = try? fileManager.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for url in contents where url.pathExtension == "app" {
                guard let bundle = Bundle(url: url),
                      let bundleID = bundle.bundleIdentifier,
                      !bundleID.isEmpty,
                      !seenBundleIDs.contains(bundleID) else { continue }

                let fallbackName = url.deletingPathExtension().lastPathComponent
                let names = localizedNames(for: bundle, fallback: fallbackName)
                guard let name = names.first, !name.isEmpty else { continue }

                seenBundleIDs.insert(bundleID)
                apps.append(InstalledApp(name: name, aliases: names, bundleID: bundleID))
            }
        }

        return apps.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedAscending || (order == .orderedSame && $0.bundleID < $1.bundleID)
        }
    }
}
