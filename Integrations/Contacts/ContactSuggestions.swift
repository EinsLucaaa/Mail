import Foundation
import Contacts
import Observation
@MainActor @Observable final class ContactSuggestions {
    var addresses: [String] = []
    var error: String?
    func request() async {
        do {
            let granted = try await CNContactStore().requestAccess(for: .contacts)
            guard granted else { return }
            let results = try await Task.detached {
                let request = CNContactFetchRequest(keysToFetch: [CNContactGivenNameKey as CNKeyDescriptor, CNContactFamilyNameKey as CNKeyDescriptor, CNContactEmailAddressesKey as CNKeyDescriptor])
                var values: [String] = []
                try CNContactStore().enumerateContacts(with: request) { contact, _ in
                    let name = "\(contact.givenName) \(contact.familyName)".trimmingCharacters(in: .whitespaces)
                    values.append(contentsOf: contact.emailAddresses.map { name.isEmpty ? String($0.value) : "\(name) <\($0.value)>" })
                }
                return values.sorted()
            }.value
            addresses = results
        } catch { self.error = error.localizedDescription }
    }
    func matches(_ text: String) -> [String] {
        let term = text.components(separatedBy: ",").last?.trimmingCharacters(in: .whitespaces) ?? ""
        guard term.count >= 2 else { return [] }; return Array(addresses.filter { $0.localizedCaseInsensitiveContains(term) }.prefix(6))
    }
}
