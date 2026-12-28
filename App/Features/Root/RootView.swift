import SwiftUI
import ZdraveCore

struct RootView: View {
    @Environment(AppSession.self) private var session
    @State private var router = Router()

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            if session.canUseApp {
                TabView(selection: $router.tab) {
                    TodayView()
                        .tabItem { Label("Today", systemImage: "circle.circle") }
                        .tag(Router.Tab.today)
                    SleepView()
                        .tabItem { Label("Sleep", systemImage: "bed.double.fill") }
                        .tag(Router.Tab.sleep)
                    HealthView()
                        .tabItem { Label("Health", systemImage: "heart.fill") }
                        .tag(Router.Tab.health)
                    SettingsView()
                        .tabItem { Label("Settings", systemImage: "gearshape") }
                        .tag(Router.Tab.settings)
                }
            } else {
                SignInView()
            }
        }
        .environment(router)
        .onOpenURL { router.open($0) }
        .fullScreenCover(item: Binding(get: { router.galleryPage.map(GalleryPage.init) }, set: { router.galleryPage = $0?.page })) {
            WidgetGalleryView(page: $0.page)
        }
        .task {
            #if DEBUG
            // Simulator testing: `-ZDOpen zdrave://recovery` opens a screen without the "Open in?" prompt.
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-ZDOpen"), i + 1 < args.count, let url = URL(string: args[i + 1]) {
                try? await Task.sleep(for: .seconds(1))
                router.open(url)
            }
            #endif
        }
    }
}

struct GalleryPage: Identifiable {
    let page: Int
    var id: Int { page }
}
