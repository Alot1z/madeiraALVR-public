// SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// Local user-approved ALVR client IDs. ALVR's mDNS identity is not
/// cryptographic; this is an explicit app allowlist, not proof of device identity.
public final class MadeiraALVRClientTrustStore {
    private let defaults: UserDefaults
    private let key: String

    public init(
        defaults: UserDefaults = .standard,
        key: String = "MadeiraALVRApprovedClientIDs"
    ) {
        self.defaults = defaults
        self.key = key
    }

    public var approvedClientIDs: Set<String> {
        Set(defaults.stringArray(forKey: key) ?? [])
    }

    public func isApproved(_ clientID: String) -> Bool {
        approvedClientIDs.contains(clientID)
    }

    public func approve(_ clientID: String) {
        guard !clientID.isEmpty else { return }
        var ids = approvedClientIDs
        ids.insert(clientID)
        defaults.set(ids.sorted(), forKey: key)
    }

    public func revoke(_ clientID: String) {
        var ids = approvedClientIDs
        ids.remove(clientID)
        defaults.set(ids.sorted(), forKey: key)
    }
}
