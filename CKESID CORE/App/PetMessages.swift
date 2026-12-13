import Foundation

/// The brief classics come from Aesop, translated by V. S. Vernon Jones.
/// The other lines are original pet-sized takes on the named fables.
/// https://standardebooks.org/ebooks/aesop/fables/v-s-vernon-jones/text/single-page
struct PetMessages: Codable {
    static let interval = 300...600
    private var remaining: [Int] = []
    private var last: Int?

    mutating func next() -> String {
        if remaining.isEmpty || !remaining.allSatisfy(Self.lines.indices.contains) {
            remaining = Array(Self.lines.indices).shuffled()
            if remaining.last == last { remaining.swapAt(0, remaining.count - 1) }
        }
        let index = remaining.removeLast()
        last = index
        return Self.lines[index]
    }

    static let lines = [
        // The Hare and the Tortoise
        "Slow and steady wins the race.",
        "I timed your tiny step. It counts.",
        "My legs are short. I still get places.",
        "The finish line can wait for your feet.",
        "Pick a pace you can keep tomorrow.",
        "One lap around the Dock is still a lap.",
        "Someone has to cheer for the slow lane. Hi.",
        "You moved. The scoreboard missed it. I saw.",
        "A ten-minute start beats a perfect Monday.",
        "Leave a footprint, however small.",
        // The Crow and the Pitcher
        "One pebble closer to a sip.",
        "A stuck idea might need a smaller pebble.",
        "Try the odd little thing in your pocket.",
        "The water rose while the crow was tinkering.",
        "Your first idea can be the stepping stone.",
        "One pixel can change a whole expression.",
        "Give the scrappy version a turn.",
        "Big pitcher. Tiny beak. Excellent experiment.",
        "What would you try with half the tools?",
        "Make a little room for a strange idea.",
        // The Lion and the Mouse
        "Small paws can untie a big problem.",
        "Help can arrive wearing whiskers.",
        "Ask for a paw. Mine is available.",
        "One loose knot is a fine place to start.",
        "Someone remembers your little kindness.",
        "Even a lion needs a second pair of paws.",
        "A tiny favor can travel surprisingly far.",
        "I can guard your cursor while you breathe.",
        "A thank-you fits in the smallest window.",
        "Let someone be useful to you today.",
        // The North Wind and the Sun; The Oak and the Reeds
        "Try the sunny approach on yourself.",
        "A softer touch might open that door.",
        "Ease your grip. See what moves.",
        "That stubborn knot could use some daylight.",
        "You can bend and still have roots.",
        "A change of plan looks good on you.",
        "Even reeds take a sideways day.",
        "Try the gentler version of that sentence.",
        "Let your shoulders drop one pixel.",
        "A warm hello is excellent engineering.",
        // The Boy and the Filberts; The Dog and the Shadow
        "One good thing fits in an open paw.",
        "You can put one of those tasks down.",
        "Pick one tab to come home to.",
        "Give one idea the whole windowsill.",
        "Keep the good bit that's already working.",
        "Chasing the shiny copy? Save the original.",
        "Today's smallest promise will fit.",
        "Leave some room in the jar for tomorrow.",
        "Hold the win you already have.",
        "Take a bite small enough to enjoy.",
        // The Farmer and His Sons; The Grasshopper and the Ants
        "The digging is doing something.",
        "Plant one sentence. See what grows.",
        "A blank patch is a place to plant.",
        "Keep a crumb for future you.",
        "Write the note you'll need on Monday.",
        "Your rough draft is very good soil.",
        "Give that seed a day underground.",
        "Water the thing you want more of.",
        "Practice looks quiet from above ground.",
        "Pack one good idea for a rainy day.",
        // The Peacock and the Crane; The Fox and the Leopard
        "Plain wings still get a grand view.",
        "Your best feature might be invisible.",
        "I've checked. Your stripes suit you.",
        "That useful little skill is yours to keep.",
        "Bring your odd feather along.",
        "A clever thought needs no fancy coat.",
        "There's room in the sky for your wings.",
        "Fly the route that fits your feathers.",
        "One honest sketch has its own plumage.",
        "I like what happens when you do it your way.",
        // Father and Sons; The Horse and the Ass
        "Lend a paw before the load gets heavy.",
        "Share the annoying bit with a friend.",
        "You may borrow my very small backbone.",
        "Two twigs make a sturdier bridge.",
        "Put the tricky piece between two brains.",
        "A good teammate saves you a trip.",
        "Carry the corner you can reach.",
        "Tiny sticks make a remarkably strong bundle.",
        "Ask the quiet person what they noticed.",
        "Leave a little daylight for a second opinion.",
        // The Stag at the Pool; The Travellers and the Plane-Tree
        "Thank the feet that got you here.",
        "A shade tree earns its keep quietly.",
        "Count one thing that made today easier.",
        "Your ordinary tools did good work today.",
        "Someone planted the shade. Pass it on.",
        "Take the shady bench for a minute.",
        "Notice the little thing holding it together.",
        "The handrail deserves a little love, too.",
        "Sit beside your idea for a moment.",
        "Rest those hardworking paws.",
        // The Crab and His Mother; The Boasting Traveller
        "Show me the wobbly first step.",
        "Try one sideways step. Crabs swear by it.",
        "A tiny demo settles a long debate.",
        "Draw the thing you're trying to explain.",
        "Make a sample small enough to finish.",
        "I'll clap for the rehearsal, too.",
        "Build one corner you can point to.",
        "Test it with the tools on your desk.",
        "Your messy example might help someone.",
        "Give the idea a pair of feet.",
        // The Fox and the Lion; The Wild Boar and the Fox; The Astronomer
        "Say hello to the scary task first.",
        "The second visit usually feels smaller.",
        "Sharpen your pencil while the woods are quiet.",
        "A little rehearsal makes a softer landing.",
        "Look at the stars. Mind the next step.",
        "Leave a breadcrumb where you stopped.",
        "Tomorrow likes a clearly named file.",
        "Wave at the big thing. Then do the little bit.",
        "Pack curiosity. It travels light.",
        "That familiar monster used to be new.",
        // Short morals from Father and Sons, The Crab and His Mother,
        // The Lioness and the Vixen, and The Serpent and the Eagle.
        "Union is strength.",
        "Example is better than precept.",
        "Quality, not quantity.",
        "One good turn deserves another."
    ]
}

struct PetMeal: Codable {
    static let invitation = "play some music and feed me"
    private(set) var asked: Date?
    private(set) var fed: Date?

    func needsInvitation(_ now: Date, calendar: Calendar = .current) -> Bool {
        ![asked, fed].compactMap { $0 }.contains { calendar.isDate($0, inSameDayAs: now) }
    }
    func hungry(_ now: Date, calendar: Calendar = .current) -> Bool {
        asked.map { calendar.isDate($0, inSameDayAs: now) } == true
            && fed.map { calendar.isDate($0, inSameDayAs: now) } != true
    }
    mutating func invite(at now: Date) { asked = now }
    mutating func finish(at now: Date) { fed = now }
}
