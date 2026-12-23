import Contacts
import MessageUI
import SwiftUI

/// A text Ari wrote. Only you can send it: iOS shows it with a Send button and never lets an app press that.
struct Draft: Equatable {
    let to: String?
    let message: String

    @MainActor static var possible: Bool { MFMessageComposeViewController.canSendText() }

    /// The number for a name, from your contacts, which never leave the phone. Nil when it isn't clear who that is, so you pick.
    static func number(for name: String) async -> String? {
        if name.filter(\.isNumber).count >= 3, name.allSatisfy({ $0.isNumber || "+-(). ".contains($0) }) { return name }
        guard !name.isEmpty, (try? await CNContactStore().requestAccess(for: .contacts)) == true else { return nil }
        return await Task.detached {
            let keys = [CNContactFormatter.descriptorForRequiredKeys(for: .fullName), CNContactPhoneNumbersKey as CNKeyDescriptor]
            let found = ((try? CNContactStore().unifiedContacts(matching: CNContact.predicateForContacts(matchingName: name), keysToFetch: keys)) ?? []).filter { !$0.phoneNumbers.isEmpty }
            let exact = found.filter { CNContactFormatter.string(from: $0, style: .fullName)?.localizedCaseInsensitiveCompare(name) == .orderedSame }
            guard let one = exact.count == 1 ? exact.first : found.count == 1 ? found.first : nil else { return nil }
            let mobile = one.phoneNumbers.first { [CNLabelPhoneNumberMobile, CNLabelPhoneNumberiPhone].contains($0.label) }
            return (mobile ?? one.phoneNumbers.first)?.value.stringValue
        }.value
    }
}

struct DraftView: UIViewControllerRepresentable {
    let draft: Draft

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> MFMessageComposeViewController {
        let sheet = MFMessageComposeViewController()
        sheet.messageComposeDelegate = context.coordinator
        sheet.body = draft.message
        sheet.recipients = draft.to.map { [$0] }
        return sheet
    }

    func updateUIViewController(_: MFMessageComposeViewController, context _: Context) {}

    final class Coordinator: NSObject, MFMessageComposeViewControllerDelegate {
        func messageComposeViewController(_: MFMessageComposeViewController, didFinishWith result: MessageComposeResult) {
            Task { @MainActor in
                Ari.shared.draft = nil
                if result == .failed { Ari.shared.problem = "That text wasn't sent." }
            }
        }
    }
}
