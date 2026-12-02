// swift-tools-version: 6.0
import Foundation
import PackageDescription

// Les cibles de TEST ne sont déclarées que si leur dossier est là : la source publiée n'a pas FitraCore/Tests, et sans lui SwiftPM refuse le manifeste
// (« Source files for target … should be located under 'Tests/…' »). Dans le dépôt de travail, rien ne change.
let tests: [Target] = FileManager.default.fileExists(atPath: Context.packageDirectory + "/Tests") ? [
    .testTarget(name: "FitraSanteTests", dependencies: ["FitraCore", "FitraSante"]),
    .testTarget(
        name: "FitraCoreTests",
        dependencies: ["FitraCore", "FitraVoixEnLigne"],
        resources: [.copy("Resources/vecteurs-association.json"), .copy("Resources/scenarios-association.json"),
                    .copy("Resources/proposition-ia-demo.json"), .copy("Resources/filtre-vecteurs.json"), .copy("Resources/refus-demo-vecteurs.json"),
                    .copy("Resources/vecteurs-intro.json"), .copy("Resources/vecteurs-voix.json"),
                    // les copies de RÉFÉRENCE de la charte 1.0 : l'appli ne l'embarque plus, elle la lit sur fitra.life
                    .copy("Resources/charte")]
    )
] : []

// FitraCore : la logique de l'appli Fitra pour iPhone et Apple Watch, sans aucune interface.
// Elle se teste sur l'hôte (`swift test`). La v1 est SANS HealthKit : la partie qui touche le système (Santé, notifications, micro)
// est gardée à part dans la cible `FitraSante` (`LecteurApple.swift`, compilée seulement pour iOS et watchOS), qui n'est PAS un produit :
// aucune cible de l'appli ne peut la lier. Elle resservira pour la version de la Sàrl.
let package = Package(
    name: "FitraCore",
    platforms: [.iOS(.v17), .watchOS(.v10), .macOS(.v14)],
    products: [
        .library(name: "FitraCore", targets: ["FitraCore"])
    ],
    targets: [
        .target(name: "FitraCore"),
        .target(name: "FitraSante", dependencies: ["FitraCore"]),
        // Les voix EN LIGNE à clé (ElevenLabs, Azure, Google) : PAS un produit (comme FitraSante) : l'App Store ne la lie jamais. L'appli compile ses fichiers
        // elle-même, sous la condition DEVELOPPEUR seulement ; ici, elle sert aux tests (SWIFT_PACKAGE).
        .target(name: "FitraVoixEnLigne", dependencies: ["FitraCore"])
    ] + tests
)
