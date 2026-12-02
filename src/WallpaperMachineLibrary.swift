import Foundation

struct WallpaperMachineLibrary {
    struct Wallpaper {
        enum Kind: String { case video, scene }

        let title: String
        let kind: Kind
        let file: URL
    }

    private struct Project: Decodable {
        let title: String?
        let type: String
        let file: String?
    }

    static let videoExtensions = ["mp4", "mov", "m4v", "webm"]

    static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/WallpaperMachine/Library", isDirectory: true)
    }

    static func directoryURL(for savedPath: String?) -> URL {
        guard let savedPath else { return defaultURL }
        let expandedPath = (savedPath as NSString).expandingTildeInPath
        guard expandedPath.hasPrefix("/") else { return defaultURL }
        return URL(fileURLWithPath: expandedPath, isDirectory: true).standardizedFileURL
    }

    static func wallpapers(in library: URL = defaultURL) throws -> [Wallpaper] {
        let projects = try FileManager.default.contentsOfDirectory(
            at: library, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: .skipsHiddenFiles
        )
        return projects.compactMap { wallpaper(in: $0) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    static func containsVideo(_ file: URL, in library: URL) -> Bool {
        let root = library.resolvingSymlinksInPath().standardizedFileURL
        let file = file.resolvingSymlinksInPath().standardizedFileURL
        let rootParts = root.pathComponents
        let fileParts = file.pathComponents
        guard fileParts.starts(with: rootParts), fileParts.count >= rootParts.count + 2 else { return false }
        let directory = root.appendingPathComponent(fileParts[rootParts.count], isDirectory: true)
        guard let project = wallpaper(in: directory) else { return false }
        return project.kind == .video && project.file == file
    }

    static func isVideoFile(_ file: URL) -> Bool {
        videoExtensions.contains(file.pathExtension.lowercased())
            && (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }

    private static func wallpaper(in directory: URL) -> Wallpaper? {
        guard let properties = try? directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              properties.isDirectory == true, properties.isSymbolicLink != true,
              let manifest = localFile("project.json", in: directory),
              let data = try? Data(contentsOf: manifest),
              let project = try? JSONDecoder().decode(Project.self, from: data),
              let kind = Wallpaper.Kind(rawValue: project.type.lowercased())
        else { return nil }

        let declaredFile = project.file.flatMap { localFile($0, in: directory) }
        let file: URL?
        switch kind {
        case .video:
            file = declaredFile.flatMap { videoExtensions.contains($0.pathExtension.lowercased()) ? $0 : nil }
        case .scene:
            file = declaredFile.flatMap { $0.pathExtension.lowercased() == "pkg" ? $0 : nil }
                ?? localFile("scene.pkg", in: directory)
        }

        guard let file else { return nil }
        let title = project.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        return Wallpaper(title: title.flatMap { $0.isEmpty ? nil : $0 } ?? directory.lastPathComponent,
                         kind: kind, file: file)
    }

    private static func localFile(_ name: String, in directory: URL) -> URL? {
        guard !name.isEmpty, !name.hasPrefix("/") else { return nil }
        let root = directory.resolvingSymlinksInPath().standardizedFileURL
        let file = root.appendingPathComponent(name).standardizedFileURL.resolvingSymlinksInPath()
        guard file.path.hasPrefix(root.path + "/"),
              (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        else { return nil }
        return file
    }
}
