import AppKit
import Foundation

// MARK: - Clipboard

struct ClipItem: Codable, Identifiable {
    enum Kind: String, Codable { case text, url, image, file }

    var id: String = UUID().uuidString
    var kind: Kind
    var text: String = ""
    var imageFile: String? = nil
    var createdAt: Date = Date()
    var pinned: Bool = false

    var previewTitle: String {
        switch kind {
        case .text, .url:
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "\n", with: " ")
        case .image:
            return "图片"
        case .file:
            return text.split(separator: "\n").last.map { URL(fileURLWithPath: String($0)).lastPathComponent } ?? "文件"
        }
    }

    var kindSymbol: String {
        switch kind {
        case .text: return "text.alignleft"
        case .url: return "link"
        case .image: return "photo"
        case .file: return "folder"
        }
    }

    var kindTitle: String {
        switch kind {
        case .text: return "文本"
        case .url: return "链接"
        case .image: return "图片"
        case .file: return "文件"
        }
    }
}

// MARK: - Notes

struct NoteItem: Codable, Identifiable {
    var id: String = UUID().uuidString
    var title: String = ""
    var body: String = ""
    var color: String = "none"
    var pinned: Bool = false
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    var displayTitle: String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { return t }
        for line in body.split(separator: "\n") {
            let s = line.trimmingCharacters(in: .whitespaces)
            if s.isEmpty || s == "- [ ]" || s == "- [x]" || s.hasPrefix("#") { continue }
            return String(s.prefix(40))
        }
        return "无标题笔记"
    }

    var excerpt: String {
        let lines = body.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
        let joined = lines.joined(separator: " ")
        return joined.isEmpty ? "空白笔记" : String(joined.prefix(80))
    }
}

enum NoteColor: String, CaseIterable {
    case none, amber, blue, green, rose, purple

    var hex: UInt32 {
        switch self {
        case .none: return 0x9A9AA0
        case .amber: return 0xF5A623
        case .blue: return 0x3B82F6
        case .green: return 0x30B35A
        case .rose: return 0xF0567A
        case .purple: return 0x8B5CF6
        }
    }

    var title: String {
        switch self {
        case .none: return "无颜色"
        case .amber: return "琥珀黄"
        case .blue: return "晴空蓝"
        case .green: return "森林绿"
        case .rose: return "玫瑰粉"
        case .purple: return "薰衣草"
        }
    }

    static func color(named name: String) -> NoteColor { NoteColor(rawValue: name) ?? .none }
    static func nsColor(named name: String) -> NSColor { (NoteColor(rawValue: name) ?? .none).nsColor }
}

extension NoteColor {
    var nsColor: NSColor { NSColor(hex: hex) }
}

// MARK: - Command Mode

enum CommandKind: String, Codable, CaseIterable {
    case builtin, app, url, snippet, shell

    var title: String {
        switch self {
        case .builtin: return "内置动作"
        case .app: return "打开应用"
        case .url: return "打开网址"
        case .snippet: return "输入文本"
        case .shell: return "运行命令"
        }
    }
}

struct CustomCommand: Codable, Identifiable {
    var id: String = UUID().uuidString
    var key: String
    var name: String
    var kind: CommandKind
    var payload: String = ""
    var symbol: String = "bolt.fill"
}

struct BuiltinCommand {
    let key: String
    let id: String
    let title: String
    let subtitle: String
    let symbol: String
}

enum BuiltinCommands {
    static let all: [BuiltinCommand] = [
        .init(key: "B", id: "openPanel", title: "TuckBar 面板", subtitle: "收纳面板", symbol: "rectangle.topthird.inset.filled"),
        .init(key: "Space", id: "openLauncher", title: "启动台", subtitle: "", symbol: "square.grid.2x2"),
        .init(key: "V", id: "openClipboard", title: "剪贴板", subtitle: "", symbol: "doc.on.clipboard"),
        .init(key: "N", id: "openNotes", title: "笔记", subtitle: "", symbol: "note.text"),
        .init(key: "S", id: "snipCapture", title: "截屏", subtitle: "", symbol: "viewfinder"),
        .init(key: "P", id: "snipPin", title: "贴图", subtitle: "", symbol: "pin"),
        .init(key: "T", id: "toggleTuck", title: "切换顶栏收纳", subtitle: "清爽", symbol: "eye.slash"),
        .init(key: ",", id: "openSettings", title: "设置", subtitle: "", symbol: "gearshape")
    ]

    static let reservedKeys: Set<String> = Set(all.map { $0.key.uppercased() })

    /// Maps a key event to a command key name. Space is special-cased by key code.
    static func keyName(characters: String, keyCode: UInt16) -> String {
        if keyCode == 49 { return "Space" }
        let s = characters.uppercased()
        return s.isEmpty ? "" : String(s.prefix(1))
    }
}

// MARK: - File Shelf

struct ShelfItem: Codable, Identifiable {
    enum Kind: String, Codable { case file, image, text }

    var id: String = UUID().uuidString
    var kind: Kind
    var path: String = ""
    var name: String = ""
    var text: String = ""
    var addedAt: Date = Date()

    var displayName: String {
        switch kind {
        case .file:
            return URL(fileURLWithPath: path).lastPathComponent
        case .image:
            return name.isEmpty ? "图片.png" : name
        case .text:
            let first = text.split(separator: "\n").first.map(String.init)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return first.isEmpty ? "文本" : String(first.prefix(24))
        }
    }

    var isMissing: Bool {
        guard kind != .text else { return false }
        return !FileManager.default.fileExists(atPath: path)
    }
}
