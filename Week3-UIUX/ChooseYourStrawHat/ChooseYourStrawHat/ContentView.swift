//
//  ContentView.swift
//  ChooseYourStrawHat
//

import SwiftUI
import SpriteKit
import AVFoundation
import UIKit
import AudioToolbox

// MARK: - Shared App State
final class GameSettings: ObservableObject {
    @Published var selectedCharacter: String = "luffyImage" // default
}

// MARK: - Disable swipe-back (left-edge pop) helper
struct NavigationSwipeBackDisabled: ViewModifier {
    let disabled: Bool
    func body(content: Content) -> some View {
        content.background(NavConfigurator(disabled: disabled))
    }

    private struct NavConfigurator: UIViewControllerRepresentable {
        let disabled: Bool
        func makeUIViewController(context: Context) -> UIViewController { UIViewController() }
        func updateUIViewController(_ vc: UIViewController, context: Context) {
            vc.navigationController?.interactivePopGestureRecognizer?.isEnabled = !disabled
        }
    }
}
extension View {
    func disableNavigationSwipeBack(_ disabled: Bool) -> some View {
        modifier(NavigationSwipeBackDisabled(disabled: disabled))
    }
}

// MARK: - Animated background used in onboarding/welcome
struct SwayBackground: View {
    @State private var sway = false
    var body: some View {
        Image("backGround")
            .resizable()
            .scaledToFill()
            .scaleEffect(1.06)
            .offset(x: sway ? 18 : -18)
            .animation(.easeInOut(duration: 4).repeatForever(autoreverses: true), value: sway)
            .ignoresSafeArea()
            .onAppear { sway = true }
            .allowsHitTesting(false)
    }
}

// MARK: - SpriteKit Scene (paddle controller + bouncing character + cannonballs)
final class DodgeScene: SKScene {
    // Injected by SwiftUI
    var selectedCharacter: String = "luffyImage"

    // Callbacks to SwiftUI
    var onScore: ((Int)->Void)?
    var onGameOver: (()->Void)?

    // Nodes
    private let paddle = SKSpriteNode(color: .brown, size: CGSize(width: 140, height: 22))
    private let character = SKSpriteNode()

    // Manual vertical physics
    private var vy: CGFloat = 720                // initial upward velocity (pts/sec)
    private let g: CGFloat = -1440               // gravity (pts/sec^2)  ⇒ ~1s bounce cycle
    private var lastT: TimeInterval?

    // Paddle movement
    private var targetX: CGFloat = 0
    private let paddleLerp: CGFloat = 0.25       // smoothing

    // Game state
    private var score: Int = 0
    private var isDead = false

    // Obstacle tuning
    private let obstacleSpawnInterval: TimeInterval = 0.9
    private var obstacleSpeed: CGFloat = 260     // ramps a bit with score

    private var contactY: CGFloat {              // where the character "hits" the board
        paddle.position.y + paddle.size.height/2 + character.size.height/2
    }

    // MARK: - Lifecycle
    override func didMove(to view: SKView) {
        backgroundColor = .clear

        // Water 7 background
        let bg = SKSpriteNode(imageNamed: "water7image")
        bg.position = CGPoint(x: frame.midX, y: frame.midY)
        bg.size = frame.size
        bg.zPosition = -1
        addChild(bg)

        // Paddle
        paddle.position = CGPoint(x: size.width * 0.5, y: 90)
        paddle.zPosition = 5
        addChild(paddle)
        targetX = paddle.position.x

        // Character (selected Straw Hat)
        let texture = SKTexture(imageNamed: selectedCharacter)
        character.texture = texture
        character.size = CGSize(width: 64, height: 64)
        character.position = CGPoint(x: paddle.position.x, y: contactY)
        character.zPosition = 6
        character.name = "character"
        addChild(character)

        startSpawningObstacles()
    }

    // MARK: - Spawning
    private func startSpawningObstacles() {
        let spawn = SKAction.run { [weak self] in self?.spawnCannonball() }
        let wait = SKAction.wait(forDuration: obstacleSpawnInterval)
        run(.repeatForever(.sequence([spawn, wait])), withKey: "spawner")
    }

    private func spawnCannonball() {
        guard !isDead else { return }
        let cannonball = SKSpriteNode(imageNamed: "cannonballImage")
        cannonball.name = "obstacle"
        cannonball.size = CGSize(width: 50, height: 50)
        let x = CGFloat.random(in: 50...(size.width - 50))
        cannonball.position = CGPoint(x: x, y: size.height + 30)
        cannonball.zPosition = 4
        addChild(cannonball)

        let distance = size.height + 60
        let duration = TimeInterval(distance / obstacleSpeed)

        let move = SKAction.moveBy(x: 0, y: -distance, duration: duration)
        let remove = SKAction.removeFromParent()
        let scoreAction = SKAction.run { [weak self] in
            guard let self, !self.isDead else { return }
            self.score += 1
            self.onScore?(self.score)
            if self.score % 6 == 0 { self.obstacleSpeed += 18 } // small difficulty ramp
        }
        cannonball.run(.sequence([move, scoreAction, remove]))
    }

    // MARK: - Input (drag anywhere to move the board/paddle)
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let t = touches.first { targetX = clampPaddleX(t.location(in: self).x) }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let t = touches.first { targetX = clampPaddleX(t.location(in: self).x) }
    }
    private func clampPaddleX(_ x: CGFloat) -> CGFloat {
        let minX = paddle.size.width/2
        let maxX = size.width - paddle.size.width/2
        return max(minX, min(maxX, x))
    }

    // MARK: - Loop
    override func update(_ currentTime: TimeInterval) {
        guard !isDead else { return }

        // dt
        let dt: CGFloat
        if let last = lastT { dt = CGFloat(currentTime - last) } else { dt = 0 }
        lastT = currentTime

        // Move paddle toward target, keep character x locked to paddle
        paddle.position.x += (targetX - paddle.position.x) * paddleLerp
        character.position.x = paddle.position.x

        // Vertical physics (manual integrator)
        vy += g * dt
        character.position.y += vy * dt

        // Bounce off the contact plane above the paddle
        if character.position.y <= contactY, vy < 0 {
            character.position.y = contactY
            vy = 720
        }

        // Collision check (AABB) vs obstacles
        enumerateChildNodes(withName: "obstacle") { node, _ in
            if node.frame.intersects(self.character.frame) {
                self.triggerGameOver()
            }
        }
    }

    // MARK: - Game Over / Restart
    private func triggerGameOver() {
        guard !isDead else { return }
        isDead = true
        removeAction(forKey: "spawner")
        enumerateChildNodes(withName: "obstacle") { node, _ in node.removeAllActions() }
        // Haptics + classic vibrate
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        onGameOver?()
    }

    func reset() {
        isDead = false
        score = 0
        removeAllActions()
        enumerateChildNodes(withName: "obstacle") { node, _ in node.removeFromParent() }
        vy = 720
        lastT = nil
        paddle.position = CGPoint(x: size.width * 0.5, y: 90)
        targetX = paddle.position.x
        character.position = CGPoint(x: paddle.position.x, y: contactY)
        obstacleSpeed = 260
        startSpawningObstacles()
    }
}

// MARK: - GameView (SpriteKit + music + HUD + restart + no swipe-back)
struct GameView: View {
    @EnvironmentObject var settings: GameSettings
    @Environment(\.dismiss) private var dismiss

    @State private var sceneRef: DodgeScene?
    @State private var audioPlayer: AVAudioPlayer?
    @State private var isMuted: Bool = false
    @State private var score: Int = 0
    @State private var gameOver: Bool = false
    @State private var sceneSeed: Int = 0 // force fresh SKScene

    var body: some View {
        ZStack {
            SpriteView(scene: makeScene())
                .id(sceneSeed)
                .ignoresSafeArea()

            // HUD (single source of score)
            VStack {
                HStack(spacing: 12) {
                    Text("Score: \(score)")
                        .font(.headline)
                        .padding(10)
                        .background(.thinMaterial, in: Capsule())

                    Button { toggleMute() } label: {
                        Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .imageScale(.large)
                            .padding(10)
                            .background(.thinMaterial, in: Circle())
                    }
                    Spacer()
                }
                .padding([.top, .horizontal], 16)
                Spacer()
            }

            // Game Over overlay
            if gameOver {
                VStack(spacing: 14) {
                    Text("Game Over").font(.title.bold()).shadow(radius: 4)
                    Text("Final Score: \(score)").font(.headline)
                    Button {
                        score = 0
                        gameOver = false
                        sceneRef = nil
                        sceneSeed &+= 1 // hard reset scene
                    } label: {
                        Text("Restart")
                            .font(.headline.bold())
                            .foregroundColor(.white)
                            .padding(.vertical, 12)
                            .padding(.horizontal, 28)
                            .background(Capsule().fill(Color.red))
                            .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
                    }
                }
                .padding(24)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
            }
        }
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { dismiss() } label: {
                    Label("Back", systemImage: "chevron.left")
                }
            }
        }
        .disableNavigationSwipeBack(true)
        .onAppear { startMusicIfNeeded() }
        .onDisappear { audioPlayer?.stop() }
    }

    private func makeScene() -> SKScene {
        let s = DodgeScene(size: UIScreen.main.bounds.size)
        s.scaleMode = .resizeFill
        s.selectedCharacter = settings.selectedCharacter
        s.onScore = { score in self.score = score }
        s.onGameOver = { self.gameOver = true }
        sceneRef = s
        return s
    }

    private func startMusicIfNeeded() {
        guard let url = Bundle.main.url(forResource: "namiThemeMusic", withExtension: "mp3") else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            // .playback = plays with silent switch ON; remove .mixWithOthers to stop mixing with other audio.
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            let player = try AVAudioPlayer(contentsOf: url)
            player.numberOfLoops = -1
            player.volume = 1.0
            player.prepareToPlay()
            player.play()
            audioPlayer = player
            isMuted = player.volume == 0
        } catch {
            print("Music error:", error.localizedDescription)
        }
    }

    private func toggleMute() {
        guard let player = audioPlayer else { return }
        if isMuted {
            player.play()
            player.volume = 1.0
            isMuted = false
        } else {
            player.pause()
            player.volume = 0.0
            isMuted = true
        }
    }
}

// MARK: - Routing & Welcome screen
enum Route: Hashable { case onboarding }

struct ContentView: View {
    @State private var sway = false
    @State private var fontSize: CGFloat = 72
    @State private var useAltGradient = false

    var body: some View {
        NavigationStack {
            ZStack {
                SwayBackground() // animated sea bg on the welcome screen

                GeometryReader { geo in
                    let top = geo.safeAreaInsets.top
                    let y = top + geo.size.height * 0.18

                    VStack(spacing: 16) {
                        // Title
                        Text("One Piece")
                            .font(.system(size: fontSize, weight: .bold))
                            .foregroundStyle(
                                LinearGradient(
                                    colors: useAltGradient ? [.purple, .pink] : [.white, .red],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .shadow(color: .black.opacity(0.35), radius: 10, y: 2)
                            .multilineTextAlignment(.center)
                            .minimumScaleFactor(0.6)

                        // Subtitle
                        Text("Choose your Straw Hat and set sail.")
                            .font(.headline)
                            .foregroundColor(.white.opacity(0.95))
                            .frame(maxWidth: 360)
                            .multilineTextAlignment(.center)
                            .padding(.top, 2)

                        // Button
                        NavigationLink(value: Route.onboarding) {
                            Text("Start Adventure")
                                .font(.headline.bold())
                                .foregroundColor(.white)
                                .padding(.vertical, 14)
                                .padding(.horizontal, 28)
                                .background(Capsule().fill(Color.red))
                                .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 6)
                    }
                    .frame(maxWidth: .infinity, alignment: .top)
                    .padding(.top, y)
                    .padding(.horizontal, 24)
                }
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .onboarding:
                    OnboardingView()
                }
            }
        }
    }
}

// MARK: - Onboarding (background here; not in child pages)
struct OnboardingView: View {
    @State private var step = 0

    @State private var username = ""
    @State private var password = ""
    @FocusState private var focusedField: Field?
    enum Field { case user, pass }

    var body: some View {
        ZStack {
            SwayBackground()
            TabView(selection: $step) {
                loginPage.tag(0)
                CharacterSelectionView(username: username).tag(1)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .background(Color.clear)
        }
        .navigationBarBackButtonHidden(true)
    }

    private var loginPage: some View {
        VStack(spacing: 18) {
            Text("Log In")
                .font(.title.bold())
                .foregroundColor(.white)
                .shadow(radius: 6)

            VStack(spacing: 12) {
                TextField("Username", text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .textContentType(.username)
                    .submitLabel(.next)
                    .padding(.vertical, 14)
                    .padding(.horizontal, 20)
                    .frame(maxWidth: 320)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                    .focused($focusedField, equals: .user)
                    .onSubmit { focusedField = .pass }

                SecureField("Password", text: $password)
                    .textContentType(.password)
                    .submitLabel(.go)
                    .padding(.vertical, 14)
                    .padding(.horizontal, 20)
                    .frame(maxWidth: 320)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                    .focused($focusedField, equals: .pass)
                    .onSubmit { advanceIfValid() }
            }

            Button(action: advanceIfValid) {
                Text("Continue")
                    .font(.headline.bold())
                    .foregroundColor(.white)
                    .padding(.vertical, 12)
                    .padding(.horizontal, 28)
                    .background(Capsule().fill(Color.red))
                    .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
            }
            .disabled(!isValid)
            .opacity(isValid ? 1 : 0.6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 24)
        .multilineTextAlignment(.center)
    }

    private var isValid: Bool {
        !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && !password.isEmpty && password.count >= 4
    }

    private func advanceIfValid() {
        guard isValid else {
            if username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                focusedField = .user
            } else {
                focusedField = .pass
            }
            return
        }
        withAnimation(.easeInOut) { step = 1 }
    }
}

// MARK: - Character Selection → GameView (modern navigation)
struct CharacterSelectionView: View {
    let username: String
    @EnvironmentObject var settings: GameSettings

    @State private var pickedIndex = 0
    @State private var navigateToGame = false

    private let crew: [(name: String, image: String)] = [
        ("Luffy", "luffyImage"),
        ("Zoro", "zoroImage"),
        ("Nami", "namiImage"),
        ("Sanji", "sanjiImage"),
        ("Usopp", "usoppImage"),
    ]

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 6) {
                Text("Welcome, \(username.isEmpty ? "Pirate" : username)")
                    .font(.title2.bold())
                    .foregroundColor(.red)
                    .shadow(radius: 6)

                Text("Choose Your Straw Hat")
                    .font(.headline)
                    .foregroundColor(.red.opacity(0.9))
            }
            .multilineTextAlignment(.center)
            .padding(.top, 24)

            // Swipeable carousel
            TabView(selection: $pickedIndex) {
                ForEach(crew.indices, id: \.self) { i in
                    VStack(spacing: 10) {
                        Image(crew[i].image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 320)
                            .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
                    }
                    .padding(.horizontal, 24)
                    .tag(i)
                    .background(Color.clear)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .background(Color.clear)
            .frame(height: 390)

            Button {
                settings.selectedCharacter = crew[pickedIndex].image
                navigateToGame = true
                UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            } label: {
                Text("Select \(crew[pickedIndex].name)")
                    .font(.headline.bold())
                    .foregroundColor(.white)
                    .padding(.vertical, 12)
                    .padding(.horizontal, 24)
                    .background(Capsule().fill(Color.red))
                    .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
            }

            Spacer()
        }
        .padding(.horizontal, 16)
        .navigationBarBackButtonHidden(true)
        .navigationDestination(isPresented: $navigateToGame) {
            GameView()
        }
    }
}
