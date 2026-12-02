import Foundation

let fileManager = FileManager.default
let fixture = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
let library = fixture.appendingPathComponent("Library", isDirectory: true)
try fileManager.createDirectory(at: library, withIntermediateDirectories: true)
defer { try? fileManager.removeItem(at: fixture) }

func addProject(_ id: String, manifest: String, files: [String] = []) throws -> URL {
    let directory = library.appendingPathComponent(id, isDirectory: true)
    try fileManager.createDirectory(at: directory, withIntermediateDirectories: false)
    try Data(manifest.utf8).write(to: directory.appendingPathComponent("project.json"))
    for file in files {
        try Data([1]).write(to: directory.appendingPathComponent(file))
    }
    return directory
}

_ = try addProject("1", manifest: #"{"title":"Video","type":"video","file":"clip.MP4"}"#, files: ["clip.MP4"])
_ = try addProject("2", manifest: #"{"title":"Scene","type":"Scene","file":"scene.json"}"#, files: ["scene.pkg"])
_ = try addProject("3", manifest: #"{"type":"video","file":"../../outside.mp4"}"#)
_ = try addProject("4", manifest: "invalid JSON")
let linked = try addProject("5", manifest: #"{"type":"video","file":"linked.mp4"}"#)
let outside = fixture.appendingPathComponent("outside.mp4")
try Data([1]).write(to: outside)
try fileManager.createSymbolicLink(at: linked.appendingPathComponent("linked.mp4"), withDestinationURL: outside)

let rememberedLibrary = WallpaperMachineLibrary.directoryURL(for: library.path)
precondition(rememberedLibrary.path == library.path)
precondition(WallpaperMachineLibrary.directoryURL(for: nil) == WallpaperMachineLibrary.defaultURL)
precondition(WallpaperMachineLibrary.directoryURL(for: "relative/Library") == WallpaperMachineLibrary.defaultURL)
precondition(WallpaperMachineLibrary.directoryURL(for: "~/Library/Application Support/WallpaperMachine/Library").path
             == WallpaperMachineLibrary.defaultURL.path)

let wallpapers = try WallpaperMachineLibrary.wallpapers(in: rememberedLibrary)
precondition(wallpapers.map(\.title) == ["Scene", "Video"])
precondition(wallpapers.map(\.kind) == [.scene, .video])
precondition(wallpapers.map { $0.file.lastPathComponent } == ["scene.pkg", "clip.MP4"])
precondition(WallpaperMachineLibrary.isVideoFile(wallpapers[1].file))
precondition(WallpaperMachineLibrary.containsVideo(wallpapers[1].file, in: library))
precondition(!WallpaperMachineLibrary.containsVideo(wallpapers[0].file, in: library))
precondition(!WallpaperMachineLibrary.containsVideo(outside, in: library))
let otherClip = library.appendingPathComponent("1/other.mp4")
try Data([1]).write(to: otherClip)
precondition(!WallpaperMachineLibrary.containsVideo(otherClip, in: library))
let directoryLikeVideo = fixture.appendingPathComponent("folder.mp4", isDirectory: true)
try fileManager.createDirectory(at: directoryLikeVideo, withIntermediateDirectories: false)
precondition(!WallpaperMachineLibrary.isVideoFile(directoryLikeVideo))

let otherLibrary = fixture.appendingPathComponent("Other Library", isDirectory: true)
try fileManager.createDirectory(at: otherLibrary, withIntermediateDirectories: false)
try fileManager.copyItem(at: library.appendingPathComponent("2"), to: otherLibrary.appendingPathComponent("2"))
let otherWallpapers = try WallpaperMachineLibrary.wallpapers(in: WallpaperMachineLibrary.directoryURL(for: otherLibrary.path))
precondition(otherWallpapers.map(\.title) == ["Scene"])
print("PASS: WallpaperMachine directory selection, tilde expansion, scene fallback, and file containment")
