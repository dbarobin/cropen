import AppKit
import CropenCore
import SwiftUI

struct AboutView: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 124, height: 124).accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: "Cropen").font(.system(size: 28, weight: .semibold)).foregroundStyle(Theme.text)
                Text(tr("about.version", UpdateChecker.version)).font(.system(size: 13)).monospacedDigit().foregroundStyle(Theme.text2)
            }
            .padding(.top, 10)
            Text(tr("about.tagline")).font(.system(size: 13)).foregroundStyle(Theme.text2).padding(.top, 5)

            HStack(spacing: 0) {
                usage(model.preferences.captureCount, tr("about.captures"))
                Rectangle().fill(Theme.hairline).frame(width: 1, height: 34)
                usage(model.preferences.redactionCount, tr("about.redactions"))
            }
            .padding(.vertical, 14)
            .card()
            .padding(.top, 26)
            Text(tr("about.local")).font(.system(size: 11)).foregroundStyle(Theme.text3).padding(.top, 8)
            Spacer()

            HStack(spacing: 8) {
                Button(tr("about.repository")) { NSWorkspace.shared.open(Links.repository) }
                Button(tr("general.feedback")) { NSWorkspace.shared.open(Links.issues) }
                Button(tr("about.license")) { NSWorkspace.shared.open(Links.license) }
                Button { NSWorkspace.shared.open(Links.sponsors) } label: { Label(tr("donate.sponsor"), systemImage: "heart") }
                Button { NSWorkspace.shared.open(Links.donation) } label: { Label(tr("donate.action"), systemImage: "cup.and.saucer") }
            }
            .buttonStyle(CropenButtonStyle())
            Text(verbatim: "Copyright © 2026 Robin Wen").font(.system(size: 11)).foregroundStyle(Theme.text3).padding(.top, 14).padding(.bottom, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func usage(_ count: Int, _ title: String) -> some View {
        VStack(spacing: 3) {
            Text(count, format: .number).font(.system(size: 20, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.text)
            Text(title).font(.system(size: 11)).foregroundStyle(Theme.text2)
        }
        .frame(width: 150)
    }
}
