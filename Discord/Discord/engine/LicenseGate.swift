import Foundation
import UIKit
import CommonCrypto

/// License gate modeled on the X.app binary (com.apple.mobile.MobileHouseArrest,
/// version 5.2.0). X.app validates a license on launch, shows one of eleven
/// rejection reasons, binds the key to the device and records an expiry date.
/// This implementation keeps that exact vocabulary but validates locally: no
/// key is ever sent to a third-party server.
enum LicenseReason: String, CaseIterable {
    case keyMissing = "key_missing"
    case gateUnavailable = "gate_unavailable"
    case rejected = "rejected"
    case expired = "expired"
    case revoked = "revoked"
    case signedOut = "signed_out"
    case endpoint = "endpoint"
    case noResponse = "no_response"
    case unreadableResponse = "unreadable_response"
    case http = "http"
    case rejectedByServer = "rejected_by_server"

    var message: String {
        switch self {
        case .keyMissing: return "No key entered"
        case .gateUnavailable: return "License gate unavailable"
        case .rejected: return "Key rejected — check the code and try again"
        case .expired: return "Key expired"
        case .revoked: return "Key revoked"
        case .signedOut: return "Account signed out"
        case .endpoint: return "License endpoint unavailable"
        case .noResponse: return "No response from license gate"
        case .unreadableResponse: return "Unreadable license response"
        case .http: return "License request failed"
        case .rejectedByServer: return "Key rejected by server"
        }
    }
}

enum ActivationStatus: String {
    case granted = "granted"
    case account = "account"
    case password = "password"
    case expiresAt = "expires_at"
    case invalid = "invalid"
    case revoked = "revoked"
    case banned = "banned"
    case inactive = "inactive"
    case offline = "offline"
}

enum PairingState: String {
    case failed, cancelled, ready, enterPin = "enterPin"
    case developerMode = "developer_mode", waiting, starting, idle
    case needsSession = "needsSession"
}

struct LicenseDecision: Equatable {
    let active: Bool
    let reason: LicenseReason?
    let status: ActivationStatus?
    let expiresAt: Date?
    let deviceID: String
    let legacy: Bool
    let hasValidServerSession: Bool
    let sessionToken: String?
    let verifiedAt: Date?
    let serverAuthorized: Bool
    let apiAuthorized: Bool

    static let inactive = LicenseDecision(
        active: false, reason: .keyMissing, status: nil,
        expiresAt: nil, deviceID: "", legacy: false,
        hasValidServerSession: false, sessionToken: nil, verifiedAt: nil,
        serverAuthorized: false, apiAuthorized: false
    )
}
