import Foundation

@Observable
final class AppSelectionViewModel {
    private(set) var apps: [AppResource] = []
    var appIcons: [String: URL] = [:]
    var isLoading = false
    var errorMessage: String?

    private let api: AppStoreConnectAPI

    init(credentials: ProfileCredentials) {
        self.api = AppStoreConnectAPI(credentials: credentials)
    }

    func fetchApps() async {
        isLoading = true
        errorMessage = nil
        do {
            apps = try await api.fetchApps()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    func fetchIcons() async {
        var icons: [String: URL] = [:]
        await withTaskGroup(of: (String, URL?).self) { group in
            for app in apps {
                let bundleId = app.attributes.bundleId
                let appId = app.id
                group.addTask {
                    guard let url = URL(string: "https://itunes.apple.com/lookup?bundleId=\(bundleId)") else {
                        return (appId, nil)
                    }
                    do {
                        let (data, _) = try await URLSession.shared.data(from: url)
                        let response = try JSONDecoder().decode(ITunesLookupResponse.self, from: data)
                        if let urlString = response.results.first?.artworkUrl100,
                           let iconURL = URL(string: urlString) {
                            return (appId, iconURL)
                        }
                    } catch {}
                    return (appId, nil)
                }
            }
            for await (appId, iconURL) in group {
                if let iconURL {
                    icons[appId] = iconURL
                }
            }
        }
        appIcons = icons
    }
}
