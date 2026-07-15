import Foundation

extension TrackFamily {
    nonisolated static func classify(_ trackName: String) -> TrackFamily {
        let tokens = normalizedTokens(in: trackName)

        if matches(tokens, aliases: guideAliases) { return .guides }
        if matches(tokens, aliases: drumAliases) || tokens.isSuperset(of: ["hi", "hat"]) {
            return .drumsAndPercussion
        }
        if matches(tokens, aliases: bassAliases) { return .bass }
        if matches(tokens, aliases: guitarAliases) { return .guitars }
        if matches(tokens, aliases: keyAliases) { return .keys }
        if matches(tokens, aliases: stringAliases) { return .strings }
        if matches(tokens, aliases: windAliases) { return .windsAndBrass }
        if matches(tokens, aliases: vocalAliases) { return .vocals }
        return .other
    }

    nonisolated static func isLikelySpokenGuide(_ trackName: String) -> Bool {
        matches(normalizedTokens(in: trackName), aliases: spokenGuideAliases)
    }

    nonisolated private static func matches(_ tokens: Set<String>, aliases: Set<String>) -> Bool {
        tokens.contains { token in
            let candidate = token.trimmingCharacters(in: .decimalDigits)
            if aliases.contains(candidate) { return true }
            return aliases.contains { alias in
                alias.count >= 4 && (candidate.hasPrefix(alias) || candidate.hasSuffix(alias))
            }
        }
    }

    nonisolated private static func normalizedTokens(in name: String) -> Set<String> {
        let normalizedName = name.folding(
            options: [.caseInsensitive, .diacriticInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        )
        return Set(normalizedName
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty })
    }

    nonisolated private static let guideAliases: Set<String> = [
        "click", "clic", "count", "countoff", "cue", "cues", "guia", "guide", "metronome", "metronomo"
    ]
    nonisolated private static let spokenGuideAliases: Set<String> = ["cue", "cues", "guia", "guide"]
    nonisolated private static let drumAliases: Set<String> = [
        "bateria", "baterias", "bombo", "bongos", "caja", "cajon", "cencerro", "clap", "claps", "conga", "congas",
        "cymbal", "cymbals", "drum", "drums", "hh", "hihat", "kick", "oh", "overhead", "overheads", "palmas", "pandereta",
        "perc", "percu", "percussion", "percusion", "platillo", "platillos", "shaker", "snare", "tambourine", "tarola", "timbal",
        "timbales", "tom", "toms"
    ]
    nonisolated private static let bassAliases: Set<String> = ["bajo", "bajos", "bass"]
    nonisolated private static let guitarAliases: Set<String> = [
        "ag", "eg", "ga", "ge", "gtr", "gtrs", "guitar", "guitars", "guitarra", "guitarras"
    ]
    nonisolated private static let keyAliases: Set<String> = [
        "hammond", "key", "keyboard", "keyboards", "keys", "organ", "organo", "pad", "pads", "piano", "rhodes", "sinte",
        "sintetizador", "synth", "synthesizer", "teclado", "teclados", "teclas"
    ]
    nonisolated private static let stringAliases: Set<String> = [
        "cello", "chelo", "cuerdas", "orchestra", "orquesta", "string", "strings", "viola", "violin", "violines", "violoncello"
    ]
    nonisolated private static let windAliases: Set<String> = [
        "brass", "clarinet", "clarinete", "flauta", "flute", "horn", "horns", "metales", "sax", "saxo", "saxofon", "saxophone",
        "trombon", "trombone", "trompeta", "trumpet"
    ]
    nonisolated private static let vocalAliases: Set<String> = [
        "bgv", "bgvs", "choir", "coro", "coros", "cantante", "voice", "voices", "vocal", "vocals", "vox", "voz", "voces"
    ]
}
