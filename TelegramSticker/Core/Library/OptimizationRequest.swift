/// Nil means everything installed.
struct OptimizationRequest: Equatable {
    var packIDs: Set<String>? = nil
    var stickerIDs: Set<String>? = nil
}
