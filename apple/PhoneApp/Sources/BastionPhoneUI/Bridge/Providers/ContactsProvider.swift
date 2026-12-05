import Contacts
import Foundation

// Part 26 (CONTRACTS-26.md): Contacts provider backed by Apple's Contacts framework.

private final class ContactStoreBox: @unchecked Sendable {
    let store = CNContactStore()
}

/// Contacts provider (`source: "contacts"`).
public final class ContactsProvider: PhoneSourceProvider, Sendable {
    public let source: PhoneSource = .contacts
    private let box = ContactStoreBox()

    public init() {}

    public func permissionState() async -> PhonePermissionState {
        mapContactsAuth(CNContactStore.authorizationStatus(for: .contacts))
    }

    public func requestPermission() async -> PhonePermissionState {
        do {
            let granted = try await box.store.requestAccess(for: .contacts)
            return granted ? .allowed : mapContactsAuth(CNContactStore.authorizationStatus(for: .contacts))
        } catch {
            return mapContactsAuth(CNContactStore.authorizationStatus(for: .contacts))
        }
    }

    public func handle(action: String, params: [String: BridgeJSON]) async -> PhoneQueryOutput {
        guard await permissionState() == .allowed else {
            return .failure("Contacts access is not granted on this iPhone.")
        }
        switch action {
        case "search":
            return searchContacts(params)
        case "get":
            return getContact(params)
        case "list":
            return listContacts(params)
        case "create":
            return createContact(params)
        default:
            return .failure("Unknown contacts action '\(action)'. Valid: \(source.actions.joined(separator: ", ")).")
        }
    }

    private var keysToFetch: [CNKeyDescriptor] {
        [
            CNContactIdentifierKey as CNKeyDescriptor,
            CNContactGivenNameKey as CNKeyDescriptor,
            CNContactFamilyNameKey as CNKeyDescriptor,
            CNContactOrganizationNameKey as CNKeyDescriptor,
            CNContactJobTitleKey as CNKeyDescriptor,
            CNContactPhoneNumbersKey as CNKeyDescriptor,
            CNContactEmailAddressesKey as CNKeyDescriptor,
            CNContactPostalAddressesKey as CNKeyDescriptor,
            CNContactBirthdayKey as CNKeyDescriptor,
        ]
    }

    private func searchContacts(_ params: [String: BridgeJSON]) -> PhoneQueryOutput {
        guard let query = params["query"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !query.isEmpty else {
            return .failure("query is required.")
        }
        let limit = max(1, min(params["limit"]?.intValue ?? 50, 200))
        let lower = query.lowercased()
        var matches: [BridgeJSON] = []
        let request = CNContactFetchRequest(keysToFetch: keysToFetch)
        do {
            try box.store.enumerateContacts(with: request) { contact, stop in
                let phones = contact.phoneNumbers.map(\.value.stringValue).joined(separator: " ")
                let emails = contact.emailAddresses.map { $0.value as String }.joined(separator: " ")
                let hay = "\(contact.givenName) \(contact.familyName) \(contact.organizationName) \(phones) \(emails)".lowercased()
                if hay.contains(lower) {
                    matches.append(encodeContact(contact))
                    if matches.count >= limit {
                        stop.pointee = true
                    }
                }
            }
            return .success(.object(["contacts": .array(matches), "count": .int(matches.count)]))
        } catch {
            return .failure("Failed to search contacts: \(error.localizedDescription)")
        }
    }

    private func getContact(_ params: [String: BridgeJSON]) -> PhoneQueryOutput {
        guard let id = params["id"]?.stringValue, !id.isEmpty else {
            return .failure("id is required.")
        }
        do {
            let contact = try box.store.unifiedContact(withIdentifier: id, keysToFetch: keysToFetch)
            return .success(.object(["contact": encodeContact(contact)]))
        } catch {
            return .failure("Contact not found: \(error.localizedDescription)")
        }
    }

    private func listContacts(_ params: [String: BridgeJSON]) -> PhoneQueryOutput {
        let limit = max(1, min(params["limit"]?.intValue ?? 100, 300))
        let offset = max(0, params["offset"]?.intValue ?? 0)
        var results: [BridgeJSON] = []
        var seen = 0
        let request = CNContactFetchRequest(keysToFetch: keysToFetch)
        request.sortOrder = .givenName
        do {
            try box.store.enumerateContacts(with: request) { contact, stop in
                if seen >= offset {
                    results.append(encodeContact(contact))
                    if results.count >= limit {
                        stop.pointee = true
                    }
                }
                seen += 1
            }
            return .success(.object(["contacts": .array(results), "count": .int(results.count), "offset": .int(offset)]))
        } catch {
            return .failure("Failed to list contacts: \(error.localizedDescription)")
        }
    }

    private func createContact(_ params: [String: BridgeJSON]) -> PhoneQueryOutput {
        let given = params["given_name"]?.stringValue ?? ""
        let family = params["family_name"]?.stringValue ?? ""
        let org = params["organization"]?.stringValue ?? ""
        if given.isEmpty && family.isEmpty && org.isEmpty {
            return .failure("At least one of given_name, family_name, or organization is required.")
        }
        let contact = CNMutableContact()
        contact.givenName = given
        contact.familyName = family
        contact.organizationName = org
        if let jobTitle = params["job_title"]?.stringValue { contact.jobTitle = jobTitle }
        if let phones = params["phones"]?.stringArray {
            contact.phoneNumbers = phones.map { CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: $0)) }
        }
        if let emails = params["emails"]?.stringArray {
            contact.emailAddresses = emails.map { CNLabeledValue(label: CNLabelHome, value: $0 as NSString) }
        }
        if let bday = BridgeDates.parse(params["birthday"]?.stringValue) {
            contact.birthday = Calendar.current.dateComponents([.year, .month, .day], from: bday)
        }
        let save = CNSaveRequest()
        save.add(contact, toContainerWithIdentifier: nil)
        do {
            try box.store.execute(save)
            return .success(.object(["contact": encodeContact(contact)]))
        } catch {
            return .failure("Failed to create contact: \(error.localizedDescription)")
        }
    }

    private func encodeContact(_ c: CNContact) -> BridgeJSON {
        var obj: [String: BridgeJSON] = [
            "id": .string(c.identifier),
            "given_name": .string(c.givenName),
            "family_name": .string(c.familyName),
            "phones": .array(c.phoneNumbers.map { .string($0.value.stringValue) }),
            "emails": .array(c.emailAddresses.map { .string($0.value as String) }),
        ]
        if !c.organizationName.isEmpty { obj["organization"] = .string(c.organizationName) }
        if !c.jobTitle.isEmpty { obj["job_title"] = .string(c.jobTitle) }
        if let bday = c.birthday, let date = Calendar.current.date(from: bday) {
            obj["birthday"] = .string(BridgeDates.format(date))
        }
        if !c.postalAddresses.isEmpty {
            obj["addresses"] = .array(c.postalAddresses.map { addr in
                let v = addr.value
                return .object([
                    "street": .string(v.street),
                    "city": .string(v.city),
                    "state": .string(v.state),
                    "postal_code": .string(v.postalCode),
                    "country": .string(v.country),
                ])
            })
        }
        return .object(obj)
    }
}

private func mapContactsAuth(_ status: CNAuthorizationStatus) -> PhonePermissionState {
    switch status {
    case .authorized: .allowed
    case .notDetermined: .notAsked
    case .denied: .denied
    case .restricted: .restricted
    default:
        // Handle iOS 18 `.limited` without breaking older SDKs.
        .allowed
    }
}
