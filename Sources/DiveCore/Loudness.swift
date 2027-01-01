/// How loud the user usually speaks, and how faint a sound may be before it is no longer taken for them.
/// The recogniser makes words even out of a hum, or out of what is left of the app's own voice. Those are far below a person at the Mac.
public struct Loudness: Equatable, Sendable {
    public static let typical: Float = 0.12
    public private(set) var usual: Float
    public init(usual: Float = typical) { self.usual = usual.isFinite && usual > 0 ? min(0.5, max(0.01, usual)) : Self.typical }
    /// A quarter of the usual voice. Never above 0.03: in a day of use no sentence of a person was below 0.05, and no stray sound above 0.0275.
    public var least: Float { min(0.03, max(0.008, usual / 4)) }
    public func isFaint(_ l: Float) -> Bool { l < least }
    /// Below half of the usual voice; together with the app speaking at the same time that is suspicious.
    public func isSoft(_ l: Float) -> Bool { l < usual / 2 }
    /// Follows the user slowly, for example to another seat or another microphone.
    public mutating func heard(_ l: Float) { self = Loudness(usual: usual + (l - usual) * 0.15) }
    /// Someone who said the same twice means it, so from now on this much is enough.
    public mutating func allow(_ l: Float) { if isFaint(l) { self = Loudness(usual: l * 2.8) } }
}
