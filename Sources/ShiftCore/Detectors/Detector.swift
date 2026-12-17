import Foundation

/// Common interface for posture/stillness detectors consuming normalized `FeatureExtractionResult`s.
public protocol Detector: Sendable {
    associatedtype Event: Sendable

    mutating func process(_ extraction: FeatureExtractionResult, at timestamp: TimeInterval) -> [Event]
    mutating func reset()
}
