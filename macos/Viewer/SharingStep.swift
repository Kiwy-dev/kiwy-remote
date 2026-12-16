enum SharingStep: Equatable {
    case waiting, screen, control, network, ready

    static func next(screen: Bool?, control: Bool?, connected: Bool) -> SharingStep {
        guard let screen, let control else { return .waiting }
        if !screen { return .screen }
        if !control { return .control }
        return connected ? .ready : .network
    }
}
