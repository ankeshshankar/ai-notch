import SwiftUI
import ReviewCore

/// The Review button as a split button: the main part starts the review on the pull request's model, the chevron opens a menu
/// that starts it on another one (for this review only). The menu is drawn here, not by AppKit, so a preview can snapshot it.
struct PRReviewSplitPill: View {
    var title: String
    var symbol: String?
    var model: ReviewModel
    @Binding var menuOpen: Bool
    var help: String
    var action: () -> Void
    var onPick: (ReviewModel) -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: { menuOpen = false; action() }) {
                HStack(spacing: 4) {
                    if let symbol { Image(systemName: symbol).font(Typo.micro(.bold)).decorative() }
                    Text(title + " · " + model.label).font(Typo.label(.medium)).lineLimit(1).fixedSize()
                }
                .padding(.leading, 10).padding(.trailing, 7).padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(help)
            .ax(title)
            Rectangle().fill(Palette.ink3.opacity(0.35)).frame(width: 1, height: 14)
            Button { menuOpen.toggle() } label: {
                Image(systemName: "chevron.down").font(Typo.micro(.bold)).decorative()
                    .padding(.leading, 6).padding(.trailing, 9).padding(.vertical, 4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(ReviewModel.explanation)
            .ax("Review model")
        }
        .foregroundStyle(Palette.ink2)
        .background(Capsule().fill(Palette.chip))
        .clipShape(Capsule())
        .overlay(alignment: .topLeading) {
            if menuOpen {
                PRReviewModelMenu(current: model) { menuOpen = false; onPick($0) }
                    .offset(y: 30)
            }
        }
    }
}

struct PRReviewModelMenu: View {
    var current: ReviewModel
    var onPick: (ReviewModel) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text("Model for this review").font(Typo.micro(.semibold)).foregroundStyle(Palette.ink3)
                InfoMark(text: ReviewModel.explanation)
            }
            .padding(.horizontal, 8).padding(.top, 4).padding(.bottom, 2)
            ForEach(ReviewModel.allCases) { option in
                Button { onPick(option) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark").font(Typo.micro(.bold)).opacity(option == current ? 1 : 0).decorative()
                        Text(option.label).font(Typo.label(.medium)).foregroundStyle(Palette.ink)
                        Spacer(minLength: 10)
                        Text(option.forcesSubagents ? "Lead and reviewers" : "Lead only").font(Typo.micro()).foregroundStyle(Palette.ink3)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(option.detail)
                .ax(option.label)
            }
        }
        .padding(6)
        .frame(width: 240)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.surface))
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.card))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.ink3.opacity(0.35), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 14, y: 5)
    }
}

/// Setup: the model a review starts on when the pull request has none yet (the menu overrides it per review).
struct ReviewModelSetting: View {
    @State private var model = ReviewModel.loadDefault()

    var body: some View {
        Picker("", selection: Binding(get: { model }, set: { model = $0; ReviewModel.saveDefault($0) })) {
            ForEach(ReviewModel.allCases) { Text($0.label).tag($0) }
        }
        .labelsHidden().pickerStyle(.menu).controlSize(.small).fixedSize()
    }
}
