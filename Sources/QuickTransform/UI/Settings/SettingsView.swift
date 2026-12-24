import QuickTransformCore
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("Providers", systemImage: "cpu") { ProvidersTab() }
            Tab("Behavior", systemImage: "slider.horizontal.3") { BehaviorTab() }
            Tab("General", systemImage: "gearshape") { GeneralTab() }
        }
        .frame(minWidth: 620, minHeight: 480)
    }
}
