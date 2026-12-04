//
//  ContactFilteringService.swift
//  SpamSniper
//

import Contacts

struct ContactFilterSnapshot {
    enum PermissionState {
        case authorized
        case limited
        case denied
        case restricted
        case notDetermined
        
        var description: String {
            switch self {
            case .authorized:
                return "All contacts are checked so known people are excluded from blocking."
            case .limited:
                return "Only selected contacts are checked so saved people can be excluded from blocking."
            case .denied:
                return "Contacts access is off, so SpamSniper cannot skip numbers saved in your address book."
            case .restricted:
                return "Contacts access is restricted on this device."
            case .notDetermined:
                return "Contacts permission has not been decided yet."
            }
        }
    }
    
    let state: PermissionState
    let phoneNumbers: Set<Int64>
}

enum ContactFilteringService {
    static func currentPermissionState() -> ContactFilterSnapshot.PermissionState {
        permissionState(for: CNContactStore.authorizationStatus(for: .contacts))
    }
    
    static func requestAccessIfNeeded() async -> ContactFilterSnapshot.PermissionState {
        let store = CNContactStore()
        let state = currentPermissionState()
        guard state == .notDetermined else {
            return state
        }
        
        _ = await requestContactsAccess(store: store)
        return currentPermissionState()
    }
    
    static func loadSnapshot(selectedCountryCodes: [String] = []) async -> ContactFilterSnapshot {
        let state = currentPermissionState()
        
        guard state == .authorized || state == .limited else {
            return ContactFilterSnapshot(state: state, phoneNumbers: [])
        }
        
        let callingCodes = countryCallingCodes(selectedCountryCodes: selectedCountryCodes)
        let phoneNumbersResult: Result<Set<Int64>, Error> = await Task.detached(priority: .userInitiated) {
            fetchPhoneNumbers(countryCallingCodes: callingCodes)
        }.value
        
        switch phoneNumbersResult {
        case .success(let numbers):
            return ContactFilterSnapshot(state: state, phoneNumbers: numbers)
        case .failure:
            return ContactFilterSnapshot(state: state, phoneNumbers: [])
        }
    }
    
    private static func requestContactsAccess(store: CNContactStore) async -> Bool {
        await withCheckedContinuation { continuation in
            store.requestAccess(for: .contacts) { granted, _ in
                continuation.resume(returning: granted)
            }
        }
    }
    
    /// Calling codes that local-format contacts may be missing: the device's
    /// current region plus the regions of the selected blocklists.
    private static func countryCallingCodes(selectedCountryCodes: [String]) -> [String] {
        var callingCodes: [String] = []
        var seen = Set<String>()
        
        func append(_ callingCode: String?) {
            guard let callingCode, !callingCode.isEmpty, seen.insert(callingCode).inserted else {
                return
            }
            callingCodes.append(callingCode)
        }
        
        append(CountryCallingCodes.callingCode(forRegionCode: Locale.current.region?.identifier ?? ""))
        for countryCode in selectedCountryCodes {
            append(CountryCallingCodes.callingCode(forRegionCode: countryCode))
        }
        
        return callingCodes
    }
    
    private nonisolated static func fetchPhoneNumbers(countryCallingCodes: [String]) -> Result<Set<Int64>, Error> {
        let store = CNContactStore()
        let keys: [CNKeyDescriptor] = [CNContactPhoneNumbersKey as CNKeyDescriptor]
        let request = CNContactFetchRequest(keysToFetch: keys)
        var collected = Set<Int64>()
        
        do {
            try store.enumerateContacts(with: request) { contact, _ in
                for phone in contact.phoneNumbers {
                    collected.formUnion(
                        PhoneNumberNormalizer.normalizedContactCandidates(
                            from: phone.value.stringValue,
                            countryCallingCodes: countryCallingCodes
                        )
                    )
                }
            }
            
            return .success(collected)
        } catch {
            return .failure(error)
        }
    }
    
    private static func permissionState(for status: CNAuthorizationStatus) -> ContactFilterSnapshot.PermissionState {
        switch status {
        case .authorized:
            return .authorized
        case .limited:
            return .limited
        case .denied:
            return .denied
        case .restricted:
            return .restricted
        case .notDetermined:
            return .notDetermined
        @unknown default:
            return .notDetermined
        }
    }
}
