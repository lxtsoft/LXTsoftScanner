import Foundation
import CoreGraphics

enum ScanFilter: String, CaseIterable, Codable, Identifiable {
    case smartHD
    case original
    case color
    case lighten
    case grayscale
    case blackAndWhite
    case ink

    var id: String { rawValue }

    var title: String {
        switch self {
        case .smartHD: return "智能高清"
        case .original: return "原图"
        case .color: return "彩色"
        case .lighten: return "增亮"
        case .grayscale: return "灰度"
        case .blackAndWhite: return "黑白"
        case .ink: return "墨色"
        }
    }

    var shortTitle: String {
        switch self {
        case .smartHD: return "高清"
        case .original: return "原图"
        case .color: return "彩色"
        case .lighten: return "增亮"
        case .grayscale: return "灰度"
        case .blackAndWhite: return "黑白"
        case .ink: return "墨色"
        }
    }

    var symbol: String {
        switch self {
        case .smartHD: return "wand.and.stars"
        case .original: return "photo"
        case .color: return "paintpalette"
        case .lighten: return "sun.max"
        case .grayscale: return "circle.lefthalf.filled"
        case .blackAndWhite: return "circle.righthalf.filled"
        case .ink: return "drop.halffull"
        }
    }
}

enum ScanMode: String, CaseIterable, Codable, Identifiable {
    case document
    case idCard
    case book
    case whiteboard
    case screen
    case longImage

    var id: String { rawValue }

    var title: String {
        switch self {
        case .document: return "文档"
        case .idCard: return "证件"
        case .book: return "书籍"
        case .whiteboard: return "白板"
        case .screen: return "屏幕"
        case .longImage: return "长图"
        }
    }

    var symbol: String {
        switch self {
        case .document: return "doc.text.viewfinder"
        case .idCard: return "person.text.rectangle"
        case .book: return "book.closed"
        case .whiteboard: return "rectangle.and.pencil.and.ellipsis"
        case .screen: return "display"
        case .longImage: return "rectangle.portrait.and.arrow.right"
        }
    }

    var recommendedFilter: ScanFilter {
        switch self {
        case .document, .idCard: return .smartHD
        case .book: return .lighten
        case .whiteboard: return .smartHD
        case .screen: return .color
        case .longImage: return .original
        }
    }
}

struct CropQuad: Codable, Hashable {
    var topLeft: CGPoint
    var topRight: CGPoint
    var bottomLeft: CGPoint
    var bottomRight: CGPoint

    static let full = CropQuad(
        topLeft: CGPoint(x: 0, y: 0),
        topRight: CGPoint(x: 1, y: 0),
        bottomLeft: CGPoint(x: 0, y: 1),
        bottomRight: CGPoint(x: 1, y: 1)
    )

    func clamped() -> CropQuad {
        CropQuad(
            topLeft: topLeft.clampedUnit,
            topRight: topRight.clampedUnit,
            bottomLeft: bottomLeft.clampedUnit,
            bottomRight: bottomRight.clampedUnit
        )
    }
}

struct InkStroke: Identifiable, Codable, Hashable {
    let id: UUID
    var points: [CGPoint]
    var colorHex: String
    var width: Double

    init(id: UUID = UUID(), points: [CGPoint] = [], colorHex: String = "#D13C3C", width: Double = 3) {
        self.id = id
        self.points = points
        self.colorHex = colorHex
        self.width = width
    }
}

struct WatermarkConfiguration: Codable, Hashable {
    var enabled: Bool = false
    var text: String = "LXTsoft"
    var opacity: Double = 0.16
    var angle: Double = -28
    var tiled: Bool = true
}

struct ScanPage: Identifiable, Codable, Hashable {
    let id: UUID
    let imageFileName: String
    var filter: ScanFilter
    var rotationQuarterTurns: Int
    var flipVertical: Bool
    var cropQuad: CropQuad
    var ocrText: String?
    var annotations: [InkStroke]
    let createdAt: Date

    private enum CodingKeys: String, CodingKey {
        case id, imageFileName, filter, rotationQuarterTurns, flipVertical
        case cropQuad, ocrText, annotations, createdAt
    }

    init(
        id: UUID = UUID(),
        imageFileName: String,
        filter: ScanFilter = .smartHD,
        rotationQuarterTurns: Int = 0,
        flipVertical: Bool = false,
        cropQuad: CropQuad = .full,
        ocrText: String? = nil,
        annotations: [InkStroke] = [],
        createdAt: Date = Date()
    ) {
        self.id = id
        self.imageFileName = imageFileName
        self.filter = filter
        self.rotationQuarterTurns = rotationQuarterTurns
        self.flipVertical = flipVertical
        self.cropQuad = cropQuad
        self.ocrText = ocrText
        self.annotations = annotations
        self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        imageFileName = try container.decode(String.self, forKey: .imageFileName)
        filter = try container.decode(ScanFilter.self, forKey: .filter)
        rotationQuarterTurns = try container.decode(Int.self, forKey: .rotationQuarterTurns)
        flipVertical = try container.decodeIfPresent(Bool.self, forKey: .flipVertical) ?? false
        cropQuad = try container.decode(CropQuad.self, forKey: .cropQuad)
        ocrText = try container.decodeIfPresent(String.self, forKey: .ocrText)
        annotations = try container.decode([InkStroke].self, forKey: .annotations)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(imageFileName, forKey: .imageFileName)
        try container.encode(filter, forKey: .filter)
        try container.encode(rotationQuarterTurns, forKey: .rotationQuarterTurns)
        try container.encode(flipVertical, forKey: .flipVertical)
        try container.encode(cropQuad, forKey: .cropQuad)
        try container.encodeIfPresent(ocrText, forKey: .ocrText)
        try container.encode(annotations, forKey: .annotations)
        try container.encode(createdAt, forKey: .createdAt)
    }
}

struct ScanDocument: Identifiable, Codable, Hashable {
    let id: UUID
    var title: String
    var pages: [ScanPage]
    var tags: [String]
    var folder: String
    var isFavorite: Bool
    var isLocked: Bool
    var scanMode: ScanMode
    var watermark: WatermarkConfiguration
    let createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        title: String,
        pages: [ScanPage] = [],
        tags: [String] = [],
        folder: String = "我的文档",
        isFavorite: Bool = false,
        isLocked: Bool = false,
        scanMode: ScanMode = .document,
        watermark: WatermarkConfiguration = WatermarkConfiguration(),
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.pages = pages
        self.tags = tags
        self.folder = folder
        self.isFavorite = isFavorite
        self.isLocked = isLocked
        self.scanMode = scanMode
        self.watermark = watermark
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    var pageCount: Int { pages.count }
}

enum DocumentSort: String, CaseIterable, Identifiable {
    case updated
    case created
    case name

    var id: String { rawValue }

    var title: String {
        switch self {
        case .updated: return "最近修改"
        case .created: return "创建时间"
        case .name: return "名称"
        }
    }
}

enum AppPreferenceKey {
    static let defaultFilter = "defaultFilter"
    static let defaultPaper = "defaultPaper"
    static let imageQuality = "imageQuality"
    static let appLockEnabled = "appLockEnabled"
}
