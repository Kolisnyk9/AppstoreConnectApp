# Contributing

Thanks for helping out! Bug reports, ideas and pull requests are all welcome.

## Building

1. macOS 14+ and Xcode 26+.
2. Open `Appstoreconnect.xcodeproj`.
3. In **Signing & Capabilities**, set **Team** to your own team. Don't commit that change: keep your team ID out of pull requests.
4. ⌘R to run. To test uploads you need your own App Store Connect API key (App Manager or Admin) and an app with a version in **Prepare for Submission**.

The project has no third-party dependencies: SwiftUI, Swift Concurrency and CryptoKit only. Please keep it that way unless there's a strong reason.

## Project layout

```
Appstoreconnect/
├── Models/       # API models, folder scanners (screenshots, previews, header/search)
├── ViewModels/   # Business logic per screen
├── Views/        # SwiftUI views
├── Services/     # API client, JWT, Keychain, Gemini, JSON import/export
└── Helpers/      # Locale codes, flags, small utilities
```

## Pull requests

- Keep each PR focused on one change, and describe what it changes and how you tested it.
- If you change how files or folders are read (`ScreenshotSync.swift`, `AppPreviewSync.swift`, `HeaderSync.swift`, `JSONImportExportService.swift`), update [docs/FILE_FORMATS.md](docs/FILE_FORMATS.md) in the same PR: it's the contract users rely on.
- User-facing changes also belong in [GUIDE.md](GUIDE.md) and the in-app Guide (`Views/GuideView.swift`).
- Match the existing code style: Swift Concurrency (`async`/`await`), no force unwraps on API data, and comments that explain *why* rather than *what*.

## Never commit

- `.p8` keys, Issuer IDs, Key IDs, Gemini keys or any other credential
- Screenshots or data from apps you don't own
- `xcuserdata/` or other per-user Xcode files (already in `.gitignore`)

## Reporting bugs

Use the **Bug report** issue template. App Store Connect error messages are the most useful thing to include, but remove any IDs or keys first.

## License

By contributing, you agree that your contributions are licensed under the [MIT License](LICENSE).
