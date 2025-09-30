//
//  ChooseYourStrawHatApp.swift
//  ChooseYourStrawHat
//
//  Created by Trey Jennings on 9/11/25.
//

import SwiftUI

@main
struct ChooseYourStrawHatApp: App {
    @StateObject private var settings = GameSettings()
    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(settings)
        }
    }
}
