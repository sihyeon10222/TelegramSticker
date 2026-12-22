import Foundation

/// Developer-curated links only. Sticker files remain on Telegram until a user installs a pack.
nonisolated struct GalleryRecommendation: Identifiable, Sendable {
    /// The Telegram pack name.
    let id: String
    var title: String { id }
}

nonisolated enum GalleryCatalog {
    static let previewCount = 4
    /// Shown until the service's own list arrives.
    static let packs = [
        "kakaofriendsbasicminiface1dog", "mellborov", "inbumtikon", "pepepackbyrick", "peepo_pepe", "apupack0",
        "peepohd", "apuapustajahd", "dccon_real_1762389696919_by_tg_sticker_factory_bot", "pepetopanim", "honkaunderspeed"
    ].map(GalleryRecommendation.init)
}
