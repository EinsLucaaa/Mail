import SwiftUI
import MailCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct SignatureCardView: View {
    let profile: SignatureProfile
    private let ink = Color(red: 0.19, green: 0.27, blue: 0.42)
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !profile.closing.isEmpty { Text(profile.closing).font(.system(size: 16, weight: .semibold)).foregroundStyle(ink) }
            HStack(spacing: 12) {
                VStack(spacing: 5) {
                    if let data = profile.imagePNG {
                        #if os(macOS)
                        if let image = NSImage(data: data) { Image(nsImage: image).resizable().scaledToFill().frame(width: 110, height: 110).clipped() }
                        #else
                        if let image = UIImage(data: data) { Image(uiImage: image).resizable().scaledToFill().frame(width: 110, height: 110).clipped() }
                        #endif
                    }
                    Text(profile.fullName).font(.system(size: 15, weight: .semibold)).multilineTextAlignment(.center)
                    if !profile.title.isEmpty { Text(profile.title).font(.system(size: 11)).foregroundStyle(.gray).multilineTextAlignment(.center) }
                    if !profile.company.isEmpty { Text(profile.company).font(.system(size: 11)).foregroundStyle(.gray).multilineTextAlignment(.center) }
                }.frame(width: 124)
                Rectangle().fill(Color.gray.opacity(0.45)).frame(width: 1)
                VStack(alignment: .leading, spacing: 7) {
                    if !profile.phone.isEmpty { contact("Phone", profile.phone) }
                    if !profile.email.isEmpty { contact("Email", profile.email) }
                    if !profile.address.isEmpty { contact("Address", profile.address) }
                    if !profile.website.isEmpty { Text(profile.website).foregroundStyle(ink) }
                    if !profile.linkedIn.isEmpty { Text("in · LinkedIn").fontWeight(.semibold).foregroundStyle(ink) }
                }.font(.system(size: 11)).frame(maxWidth: .infinity, alignment: .leading)
            }.fixedSize(horizontal: false, vertical: true)
        }.foregroundStyle(Color(white: 0.28)).padding(14).frame(width: 360, alignment: .leading).background(.white)
    }
    private func contact(_ label: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(label).fontWeight(.semibold); Text(value).foregroundStyle(ink) }
    }
}
