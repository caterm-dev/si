import Foundation

/// A Settings-only projection; saved rules remain manageable when an app is unavailable.
struct ApplicationList {
    let applications: [InstalledApplication]

    init(discovered: [InstalledApplication], retaining identifiers: Set<String>) {
        var byID: [String: InstalledApplication] = [:]
        for application in discovered where byID[application.id] == nil {
            byID[application.id] = application
        }
        for id in identifiers where byID[id] == nil {
            byID[id] = InstalledApplication(id: id, name: id)
        }
        applications = byID.values.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    func matching(_ query: String, filter: ApplicationListFilter,
                  isEnabled: (String) -> Bool) -> [InstalledApplication] {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return applications.filter { application in
            let matchesSearch = search.isEmpty || application.name.localizedStandardContains(search)
                || application.id.localizedStandardContains(search)
            guard matchesSearch else { return false }
            switch filter {
            case .all: return true
            case .enabled: return isEnabled(application.id)
            case .disabled: return !isEnabled(application.id)
            }
        }
    }
}
