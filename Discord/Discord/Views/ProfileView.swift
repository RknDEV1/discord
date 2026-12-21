import SwiftUI

struct ProfileView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.t) private var t

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                installProfileRow
                gameSection
                noticesRow
                musicRow

                Text(String(format: t("home.footer"), state.version))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.textSecondary.opacity(0.7))
                    .padding(.bottom, 16)
            }
            .padding(.horizontal, Theme.pageInset)
            .padding(.top, 10)
        }
    }

    private var installProfileRow: some View {
        Button {
            state.openURL(AppLinks.installProfile)
        } label: {
            HStack(spacing: 12) {
                IconBadge(systemName: "person.badge.key.fill", size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Install profile")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("Regjistron këtë iPhone në Dope")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary.opacity(0.6))
            }
            .appCard(padding: 14)
        }
        .buttonStyle(.plain)
    }

    private var gameSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: t("profile.game"))

            VStack(alignment: .leading, spacing: 12) {
                Text(t("profile.game.subtitle"))
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    ForEach(FreeFireGame.allCases) { game in
                        GameCard(game: game, selected: state.selectedGame == game) {
                            state.selectedGame = game
                        }
                    }
                }
            }
            .appCard(padding: 14)
        }
    }

    private var noticesRow: some View {
        Button {
            state.showNotices = true
        } label: {
            HStack(spacing: 12) {
                IconBadge(systemName: "bell.fill", size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("profile.notices"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(t("profile.notices.subtitle"))
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary.opacity(0.6))
            }
            .appCard(padding: 14)
        }
        .buttonStyle(.plain)
    }

    private var musicRow: some View {
        HStack(spacing: 12) {
            IconBadge(systemName: "music.note", size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(t("profile.music"))
                    .font(.system(size: 14, weight: .semibold))
                Text(t("profile.music.subtitle"))
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            Toggle("", isOn: $state.musicEnabled)
                .labelsHidden()
                .tint(Theme.orange)
        }
        .appCard(padding: 14)
    }
}