import WidgetKit
import SwiftUI

@main
struct CruisrWidgetsBundle: WidgetBundle {
    var body: some Widget {
        CruisrLiveActivity()
        ScooterBatteryWidget()
        ScooterLockControl()
    }
}
