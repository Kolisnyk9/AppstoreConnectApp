import Foundation

@Observable
final class ProfileViewModel {
    private(set) var profiles: [Profile] = []
    var selectedProfile: Profile?
    var errorMessage: String?

    private let profilesKey = "savedProfiles"

    init() {
        loadProfiles()
    }

    func loadProfiles() {
        guard let data = UserDefaults.standard.data(forKey: profilesKey),
              let decoded = try? JSONDecoder().decode([Profile].self, from: data)
        else {
            profiles = []
            return
        }
        profiles = decoded
        if selectedProfile == nil {
            selectedProfile = profiles.first
        }
    }

    func addProfile(name: String, credentials: ProfileCredentials) {
        do {
            let profile = Profile(name: name)
            try KeychainService.save(credentials: credentials, for: profile.name)
            profiles.append(profile)
            saveProfiles()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func renameProfile(_ profile: Profile, to newName: String) {
        guard let index = profiles.firstIndex(where: { $0.id == profile.id }) else { return }
        let oldName = profiles[index].name
        if let creds = KeychainService.loadCredentials(for: oldName) {
            KeychainService.deleteCredentials(for: oldName)
            try? KeychainService.save(credentials: creds, for: newName)
        }
        profiles[index].name = newName
        if selectedProfile?.id == profile.id {
            selectedProfile = profiles[index]
        }
        saveProfiles()
    }

    func deleteProfile(_ profile: Profile) {
        KeychainService.deleteCredentials(for: profile.name)
        profiles.removeAll { $0.id == profile.id }
        if selectedProfile?.id == profile.id {
            selectedProfile = nil
        }
        saveProfiles()
    }

    func credentialsFor(_ profile: Profile) -> ProfileCredentials? {
        KeychainService.loadCredentials(for: profile.name)
    }

    private func saveProfiles() {
        if let data = try? JSONEncoder().encode(profiles) {
            UserDefaults.standard.set(data, forKey: profilesKey)
        }
    }
}
