import SwiftUI
import ZdraveCore

struct SignInView: View {
    @Environment(AppSession.self) private var session
    @Environment(SyncCoordinator.self) private var sync

    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            VStack(spacing: 10) {
                Text("zdrave")
                    .font(.system(size: 54, weight: .heavy, design: .rounded))
                    .foregroundStyle(
                        LinearGradient(colors: [Theme.energy, Theme.recoveryHigh], startPoint: .leading, endPoint: .trailing)
                    )
                Text("Recovery, strain, sleep, stress and energy -\nscored against your own baseline.")
                    .font(.callout)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            VStack(alignment: .leading, spacing: 12) {
                Label("Reads your Fitbit Air data from Google Health (read-only).", systemImage: "heart.text.square")
                Label("Everything is computed and stored on this iPhone.", systemImage: "iphone")
                Label("Every score shows its formula and inputs.", systemImage: "function")
            }
            .font(.footnote)
            .foregroundStyle(Theme.textSecondary)
            .zdraveCard()

            Button {
                Task {
                    if await session.signIn() { sync.syncNow(force: true) }
                }
            } label: {
                HStack {
                    if session.isSigningIn { ProgressView().tint(.black) }
                    Text(session.isSigningIn ? "Waiting for Google..." : "Continue with Google")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity, minHeight: 54)
                .foregroundStyle(.black)
                .background(Theme.textPrimary.opacity(GoogleAuth.clientID == nil ? 0.35 : 1), in: Capsule())
            }
            .disabled(session.isSigningIn || GoogleAuth.clientID == nil)

            Button {
                session.useAppleHealthOnly()
                sync.syncNow()
            } label: {
                Text("Continue with Apple Health only")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            Text("Uses the heart rate, sleep, steps and workouts that Google Health copies into Apple Health. HRV and skin temperature aren't there, so Recovery needs Google.")
                .font(.caption2).foregroundStyle(Theme.textTertiary).multilineTextAlignment(.center)

            if GoogleAuth.clientID == nil {
                Text("Google iOS client ID not set yet (Config/Shared.xcconfig).")
                    .font(.caption)
                    .foregroundStyle(Theme.recoveryMid)
            }
            if let error = session.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(Theme.recoveryLow)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 24)
    }
}
