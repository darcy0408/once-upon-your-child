import '../theme/age_band_theme.dart';
import '../theme/age_band_asset_resolver.dart';

/// Someone who lives in a scene and stays there. Companions travel with the
/// hero; residents never do. The story may let the hero meet them, and on a
/// return visit to the same scene they greet the hero as an old friend.
///
/// Names and descriptions can change by band because the scene itself changes
/// (the Sprout "Stomp with the Dinosaurs!" tile is the volcano scene, so its
/// resident is a dinosaur). Sprout = ages 5 and under; mature = 13 and up.
class SceneResident {
  final String name;
  final String whatTheyAre;
  final String personality;
  final String? sproutName;
  final String? sproutWhatTheyAre;
  final String? sproutPersonality;
  final String? matureName;
  final String? matureWhatTheyAre;
  final String? maturePersonality;

  const SceneResident({
    required this.name,
    required this.whatTheyAre,
    required this.personality,
    this.sproutName,
    this.sproutWhatTheyAre,
    this.sproutPersonality,
    this.matureName,
    this.matureWhatTheyAre,
    this.maturePersonality,
  });

  String nameForAge(int age) {
    if (age <= 5 && sproutName != null) return sproutName!;
    if (age >= 13 && matureName != null) return matureName!;
    return name;
  }

  String whatTheyAreForAge(int age) {
    if (age <= 5 && sproutWhatTheyAre != null) return sproutWhatTheyAre!;
    if (age >= 13 && matureWhatTheyAre != null) return matureWhatTheyAre!;
    return whatTheyAre;
  }

  String personalityForAge(int age) {
    if (age <= 5 && sproutPersonality != null) return sproutPersonality!;
    if (age >= 13 && maturePersonality != null) return maturePersonality!;
    return personality;
  }

  /// Wire shape for the `scene_residents` request field.
  Map<String, String> toRequestJson(int age) => {
        'name': nameForAge(age),
        'what': whatTheyAreForAge(age),
        'personality': personalityForAge(age),
      };
}

class ScenarioCard {
  final String id;
  final String emoji;
  final String title;
  final String illustration;
  final String description;
  final String conflictHook;
  final String sensoryPalette;
  final String category; // 'Magical Worlds' or 'Real-Life Heroes'
  final AgeBand? minBand; // null = all ages; set = only shown for this band and above
  final String worldBible; // Rich world description for AI consistency
  // Sprout-band (ages 2-5) specific wording — even simpler than youngTitle, and
  // matched to the sproutIllustration tile image shown in the setting picker.
  final String? sproutTitle;
  final String? sproutDescription;
  // Age-appropriate alternatives for younger children (ages 6-8, Explorer band)
  final String? youngTitle;
  final String? youngDescription;
  final String? youngConflictHook;
  final String? youngWorldBible;
  // Adventurer-band (ages 9-11) picker description — a tight, fully-visible
  // one-line hook (<=9 words) so the scene-picker tile never truncates
  // mid-word at narrow widths (S-01). Falls back to [description] when null.
  final String? adventurerDescription;
  // Age-appropriate alternatives for tweens/teens (ages 10+)
  final String? matureTitle;
  final String? matureDescription;
  final String? matureConflictHook;
  final String? matureWorldBible;
  // Age-appropriate alternative for creator band (ages 13-14) — more personal/identity-focused
  // than the adult mature framing, less whimsical than the young framing.
  // When null, falls back to matureTitle.
  final String? creatorTitle;
  // Thematic / psychological hook shown on scenario cards for Creator band.
  // A single evocative question that draws 13-14 year-olds in emotionally.
  // When null, no thematic question is shown.
  final String? creatorThematicQuestion;
  // Age-appropriate alternative for adult band (ages 18+) — existential/philosophical framing.
  // When null, falls back to matureTitle.
  final String? adultTitle;
  // Adult-band (ages 18+) picker/review description — introspective framing that
  // matches [adultTitle]. When null, descriptionForAge falls back to
  // matureDescription then description.
  final String? adultDescription;
  // Adult-band world bible — richer, psychologically grounded setting lore for 18+.
  // When null, worldBibleForAge falls back to matureWorldBible then worldBible.
  final String? adultWorldBible;
  // Evocative introspective question shown on scenario cards for the adult band (18+).
  // Mirrors creatorThematicQuestion but pitched at adult emotional complexity.
  // When null, no thematic question overlay is shown.
  final String? adultThematicQuestion;
  // Adult-band (ages 18+) scene tile image — the commissioned scenarios/adult/*
  // art. Pass the full asset path (e.g. 'assets/images/scenarios/adult/x.webp').
  // Used by illustrationForAge for 18+ before the shared adventurer scene art;
  // falls back to the standard illustration when null.
  final String? adultIllustration;
  final bool featured; // Pinned at the top of scenario selection
  // Sprout-band (ages 2-5) specific tile image, displayed instead of the
  // general illustration when the child is in the sprout band.
  final String? sproutIllustration;
  // Per-band scene art from age_band_assets/.
  // youngBandSceneId  → used for explorer band (ages 6-8); file stem in early_readers/scenes/.
  // olderBandSceneId  → used for adventurer+ (ages 9+); file stem in adventurers/scenes/ and above.
  // Both are optional — falls back to illustration when null.
  final String? youngBandSceneId;
  final String? olderBandSceneId;
  // Characters who live in this scene (see [SceneResident]). Order matters:
  // the first is the one younger heroes meet. Empty for "Imagine It" (the
  // child invents the place) and the superhero routing card.
  final List<SceneResident> residents;

  const ScenarioCard({
    required this.id,
    required this.emoji,
    required this.title,
    required this.illustration,
    required this.description,
    required this.conflictHook,
    required this.sensoryPalette,
    this.category = 'Magical Worlds',
    this.minBand,
    this.featured = false,
    this.worldBible = '',
    this.sproutTitle,
    this.sproutDescription,
    this.youngTitle,
    this.youngDescription,
    this.youngConflictHook,
    this.youngWorldBible,
    this.adventurerDescription,
    this.matureTitle,
    this.matureDescription,
    this.matureConflictHook,
    this.matureWorldBible,
    this.creatorTitle,
    this.creatorThematicQuestion,
    this.adultTitle,
    this.adultDescription,
    this.adultWorldBible,
    this.adultThematicQuestion,
    this.adultIllustration,
    this.sproutIllustration,
    this.youngBandSceneId,
    this.olderBandSceneId,
    this.residents = const [],
  });

  /// The residents a hero of [age] can meet here: one for ages 8 and under
  /// (a single new face is plenty for a short story), up to two from 9.
  List<SceneResident> residentsForAge(int age) =>
      residents.take(age <= 8 ? 1 : 2).toList();

  /// Get the title appropriate for the given age.
  String titleForAge(int age) {
    // Sprout band (ages 2-5) gets its own tile-matched wording when available.
    if (age <= 5 && sproutTitle != null) return sproutTitle!;
    // Explorer band (ages 6-8) gets the young/accessible version.
    if (age <= 8 && youngTitle != null) return youngTitle!;
    // Creator band (ages 13-14) gets an identity-focused framing when available.
    if (age >= 13 && age <= 14 && creatorTitle != null) return creatorTitle!;
    // Adult band (ages 18+) gets existential framing when available.
    if (age >= 18 && adultTitle != null) return adultTitle!;
    // Ages 13+ get the mature title if defined; Adventurer (9-12) uses standard title.
    if (age >= 13 && matureTitle != null) return matureTitle!;
    return title;
  }

  /// Get the description appropriate for the given age.
  String descriptionForAge(int age) {
    // Sprout band (ages 2-5) gets its own tile-matched description when available.
    if (age <= 5 && sproutDescription != null) return sproutDescription!;
    if (age <= 8 && youngDescription != null) return youngDescription!;
    // Adventurer band (ages 9-12): prefer the tightened picker hook so tiles
    // don't truncate; falls through to the standard description when unset.
    if (age >= 9 && age <= 12 && adventurerDescription != null) {
      return adventurerDescription!;
    }
    // Adult band (18+) gets its own introspective framing when available.
    if (age >= 18 && adultDescription != null) return adultDescription!;
    if (age >= 13 && matureDescription != null) return matureDescription!;
    return description;
  }

  /// Get the conflict hook appropriate for the given age.
  String conflictHookForAge(int age) {
    if (age <= 8 && youngConflictHook != null) return youngConflictHook!;
    if (age >= 13 && matureConflictHook != null) return matureConflictHook!;
    return conflictHook;
  }

  /// Get the world bible appropriate for the given age.
  String worldBibleForAge(int age) {
    if (age <= 8 && youngWorldBible != null) return youngWorldBible!;
    if (age >= 18 && adultWorldBible != null) return adultWorldBible!;
    if (age >= 13 && matureWorldBible != null) return matureWorldBible!;
    return worldBible;
  }

  /// Get the scenario title appropriate for the current age band.
  String titleForBand(AgeBand band) {
    switch (band) {
      case AgeBand.sprout:
        return sproutTitle ?? youngTitle ?? title;
      case AgeBand.explorer:
        return youngTitle ?? title;
      case AgeBand.adventurer:
        return title;
      case AgeBand.creator:
        // Creator band (13-14) gets identity-focused framing; falls back to matureTitle.
        return creatorTitle ?? matureTitle ?? title;
      case AgeBand.adolescent:
        return matureTitle ?? title;
      case AgeBand.adult:
        return adultTitle ?? matureTitle ?? title;
    }
  }

  /// Scenario ids with art in `assets/images/scenarios/explorer/` (mirrors
  /// the featured tiles in hero_creator_scene_page.dart).
  static const Set<String> _explorerTileArtIds = {
    'vanishing_colors',
    'crystal_cavern',
    'volcano_dragons',
    'big_feelings_quest',
  };

  /// Get the illustration path appropriate for the given age.
  /// Sprout (≤5): dedicated tile image. Explorer (6-8): youngBandSceneId art.
  /// Adventurer+ (≥9): olderBandSceneId art. Falls back to illustration.
  String illustrationForAge(int age) {
    if (age <= 5 && sproutIllustration != null) return sproutIllustration!;
    // Explorer (6-8): the four worlds on the "Where to adventure?" page have
    // their own tile art. Show that same picture on the review step, so a
    // child who tapped the crystal cave does not see an underwater turtle.
    if (age >= 6 && age <= 8 && _explorerTileArtIds.contains(id)) {
      return 'assets/images/scenarios/explorer/$id.webp';
    }
    if (age <= 8 && youngBandSceneId != null) {
      return AgeBandAssetResolver.scenePath(AgeBand.explorer, youngBandSceneId!);
    }
    // Adult band (18+): commissioned scenarios/adult/* art when available,
    // ahead of the shared adventurer+ scene art.
    if (age >= 18 && adultIllustration != null) return adultIllustration!;
    if (age >= 9 && olderBandSceneId != null) {
      return AgeBandAssetResolver.scenePath(AgeBand.adventurer, olderBandSceneId!);
    }
    return illustration;
  }
}

class ScenarioData {
  static const List<ScenarioCard> all = [
    // --- MAGICAL WORLDS ---
    ScenarioCard(
      id: 'doorway_seasons',
      emoji: '🚪',
      title: 'The Doorway Between Seasons',
      illustration: 'images/scenarios/magic_door.webp',
      description:
          'Each magic door leads to a different season. Can you find your way home?',
      conflictHook:
          'A glitch in the magic doors is mixing up winter and summer!',
      sensoryPalette:
          'Swirling leaves, changing temperatures, the smell of fresh rain and autumn wood.',
      category: 'Magical Worlds',
      worldBible:
          'A circular hall of four ornate doors — Spring (green vines), Summer (golden light), Autumn (amber leaves), Winter (frost crystals). Each door opens to a full landscape of that season. The Season Keeper, a gentle clock-like being, maintains balance. Creatures from each season (snowflake sprites, sunbeam foxes, leaf dancers, blossom bunnies) live in their own realm but visit the hall. Magic rule: carrying an object from one season into another causes playful chaos — snowballs bloom flowers, autumn leaves turn into butterflies.',
      sproutTitle: 'Zoom to the Stars!',
      sproutDescription: 'Hop in a rocket and fly up to the twinkly stars!',
      youngTitle: 'The Magic Door',
      youngDescription:
          'Open the magic door and see what fun season is waiting for you!',
      youngConflictHook:
          'Oops! The magic door opened to a silly season - snowflakes and sunflowers together!',
      youngWorldBible:
          'Four big colourful doors in a round room — a green one, a sunny one, an orange one, and a sparkly white one. Behind each door is a whole land full of that season! Friendly little animals live there — snow bunnies, sunshine birds, leaf puppies, and flower kittens. The kind Clock-Keeper makes sure everything works right.',
      matureTitle: 'The Temporal Threshold',
      matureDescription:
          'Ancient portals connect parallel timelines where seasons never end. Navigate the paradox.',
      matureConflictHook:
          'The timeline is fracturing—if you don\'t stabilize it, both worlds collapse into eternal winter.',
      matureWorldBible:
          'An ancient nexus chamber with four temporal gates, each a stable wormhole to a pocket dimension locked in perpetual season. The Chronokeeper, an ageless entity bound to a celestial orrery, regulates the energy exchange between realms. Each dimension has evolved its own civilisation adapted to eternal climate — the Winterhold with its ice-forged architecture, the Summerlands with solar-powered cities. Temporal physics: objects carried between gates retain their native time-signature, creating paradox-fields that must be resolved or they cascade into reality tears.',
      creatorTitle: "The Door You're Afraid to Open",
      creatorThematicQuestion: "What are you afraid to face?",
      adultTitle: "Doors We Can't Reopen",
      adultDescription:
          'A hall of sealed doors, each a season you left before you understood it. The work isn\'t reopening them.',
      adultWorldBible:
          'The Nexus exists between what was and what might have been — a liminal hall of doors that no longer open. Each is sealed: a summer that ended too soon, a winter you never got to finish, a season you left before you understood what it was teaching you. The Chronokeeper no longer maintains these doors — it mourns them, cataloguing what each closed door cost the traveller who walked through it. The seasons themselves are not weather here; they are states of a relationship, a career, a version of yourself you outgrew before you were ready. Some doors are warm to the touch. Some have grown cold. Physics: you can press your ear to any door and hear an echo of what was — but opening them is not the work. The work is learning why you are still standing in the hall.',
      adultThematicQuestion: "Which door do you keep coming back to?",
      sproutIllustration: 'assets/images/ui/sprout/tiles/space.webp',
      youngBandSceneId: 'star_village',
      olderBandSceneId: 'ruined_citadel',
      residents: [
        SceneResident(
          name: 'the Season Keeper',
          whatTheyAre:
              'a gentle clock-like being who keeps the four seasons in balance',
          personality:
              'calm and tick-tock tidy; a little flustered when seasons mix, but always kind',
          // Sprout's tile is "Zoom to the Stars!" — a space trip.
          sproutName: 'Twinkle',
          sproutWhatTheyAre: 'a tiny, giggly star who lives up in the sky',
          sproutPersonality:
              'bright and friendly; loves to wave and play peekaboo behind the moon',
          matureName: 'the Chronokeeper',
          matureWhatTheyAre:
              'an ageless being bound to a great celestial orrery, tending the gates between the seasons',
          maturePersonality:
              'precise and patient, quietly lonely, and glad of a visitor who stays to talk',
        ),
        SceneResident(
          name: 'Flurry',
          whatTheyAre:
              'a snowflake sprite who loves sneaking through the summer door',
          personality: 'giggly and curious; melts a little at the edges when excited',
          matureWhatTheyAre:
              'a snowflake sprite from the Winterhold who keeps slipping into the Summerlands',
          maturePersonality:
              'restless and funny, curious about every world but its own',
        ),
      ],
    ),
    ScenarioCard(
      id: 'volcano_dragons',
      emoji: '🐉',
      title: 'The Volcano of Sleeping Dragons',
      illustration: 'images/scenarios/sleeping_dragon.webp',
      description:
          'Wake the kindest dragon to stop the volcano from sneezing rainbow lava!',
      adventurerDescription:
          'Wake the kindest dragon before the volcano sneezes lava!',
      conflictHook:
          'The Fire-Sneeze Dragon is about to wake up and needs a gentle lullaby.',
      sensoryPalette:
          'Warm rumbling ground, the smell of toasted marshmallows, glowing embers.',
      category: 'Magical Worlds',
      worldBible:
          'A dormant volcano island with terraced ledges where dragons of all sizes sleep in nests of warm obsidian. The volcano rumbles gently like a purring cat. Inside, lava rivers flow in channels alongside walkable crystal bridges. Each dragon has a unique breath — rainbow fire, bubble breath, sparkle mist, warm-cookie scent. The Elder Dragon (enormous but gentle) sleeps at the caldera\'s heart. Lava flowers bloom along the paths and glow-moths light the tunnels. The dragons communicate through musical hums and only wake fully when sung to. Treasure: not gold, but memory-crystals that replay happy moments.',
      sproutTitle: 'Stomp with the Dinosaurs!',
      sproutDescription: 'Meet big, friendly dinosaurs who love to stomp and play!',
      youngTitle: 'Friendly Dragons',
      youngDescription:
          'Meet friendly dragons who love to play and go on adventures with you!',
      youngConflictHook:
          'Your dragon friend wants to learn how to blow rainbow bubbles instead of fire!',
      youngWorldBible:
          'A big warm mountain where friendly dragons sleep on cozy rock beds. The mountain hums like a lullaby. Inside are paths with glowing flowers and sparkly bridges. Each dragon does something different — one blows rainbow bubbles, one breathes warm cookie smell, one makes sparkly dust. The biggest dragon sleeps in the middle and is the friendliest of all. Little glow-bugs light the way.',
      matureTitle: 'The Dragon\'s Lair',
      matureDescription:
          'Deep within an active volcano, ancient wyrms guard secrets worth dying for.',
      matureConflictHook:
          'The alpha dragon demands tribute or annihilation. You have one chance to negotiate.',
      matureWorldBible:
          'A volcanic caldera housing the last dragon colony — a complex society with castes, customs, and a code of honour older than human civilisation. The dragons range from hatchling-sized to leviathan elders who remember the world before humans. Their lair is an architectural marvel: obsidian halls, magma forges, memory-crystal archives containing millennia of draconic history. Dragon politics are ruthless but fair — disputes are settled through riddle-contests or aerial trials. The volcano itself is alive, a symbiotic entity the dragons tend like a garden. Outsiders must prove worth through a Trial of Three: wit, courage, and compassion.',
      creatorTitle: 'What Wakes the Fire Inside',
      creatorThematicQuestion: "What wakes the fire inside?",
      adultTitle: 'The Weight of Old Fire',
      adultDescription:
          'The last dragons sleep from exhaustion, not peace. Some debts are older than memory.',
      adultIllustration: 'assets/images/scenarios/adult/volcano_dragons.webp',
      adultWorldBible:
          'The last dragon colony carries wounds older than living memory — debts of fire, broken oaths, extinctions caused by pride. The elders sleep not from peace but from exhaustion: there is nothing left to prove and no one left to prove it to. The volcanic caldera is a graveyard of decisions that felt necessary at the time. Young dragons are born already knowing the names of ancestors who failed honourably. The Trial of Three still stands, but the elders know: the real trial is what you do with fire after you have used it wrong. The volcano does not threaten — it waits, patient as grief, for someone to stop trying to control it and start listening to what it is saying.',
      adultThematicQuestion: "What are you still carrying that was never yours to carry?",
      sproutIllustration: 'assets/images/ui/sprout/tiles/dinosaurs.webp',
      youngBandSceneId: 'enchanted_forest',
      olderBandSceneId: 'tidal_shrine',
      residents: [
        SceneResident(
          name: 'the Elder Dragon',
          whatTheyAre:
              'the biggest, oldest dragon, who sleeps in a warm nest at the heart of the mountain',
          personality:
              'sleepy, warm-hearted and wise; wakes for a song and hums when happy',
          // Sprout's tile is "Stomp with the Dinosaurs!".
          sproutName: 'Rumble',
          sproutWhatTheyAre: 'a giant, gentle long-necked dinosaur',
          sproutPersonality:
              'slow and smiley; loves a stomping game and a nap in the warm sun',
          matureWhatTheyAre:
              'an ancient dragon who remembers the world before people and sleeps at the caldera\'s heart',
          maturePersonality:
              'slow to speak and hard to impress, but fair, and quietly kind to anyone who truly listens',
        ),
        SceneResident(
          name: 'Bubbles',
          whatTheyAre: 'a young dragon who breathes shimmering bubbles instead of fire',
          personality: 'eager and a little clumsy; desperate to be helpful',
          matureWhatTheyAre:
              'a young dragon still learning the colony\'s old customs, whose breath comes out as bubbles',
          maturePersonality:
              'earnest and impatient with tradition, and loyal to anyone who treats them as more than a hatchling',
        ),
      ],
    ),
    ScenarioCard(
      id: 'neon_jungle',
      emoji: '🌴',
      title: 'The Neon Jungle of Whispers',
      illustration: 'images/scenarios/glowing_forest.webp',
      description:
          'A jungle where the trees forget their colors at night unless you whisper to them.',
      conflictHook:
          'The colors are disappearing! You must find the Heart of the Jungle to bring them back.',
      sensoryPalette:
          'Glowing moss, humming vines, the sweet scent of star-fruit.',
      category: 'Magical Worlds',
      worldBible:
          'A dense tropical jungle where every plant bioluminesces — trees pulse in neon greens and blues, flowers glow hot pink and amber. The jungle is alive and sentient; it communicates through whispers carried by the wind. Whispering a kind word to a plant makes it glow brighter. The Jungle Heart is a massive ancient tree at the centre whose roots connect all life. Animals include luminous tree frogs, firefly-mane monkeys, and silk-wing parrots that echo whispers. Rivers run with water that shimmers like liquid starlight. At night, the whole jungle becomes a light show — but only if the inhabitants remember to whisper.',
      sproutTitle: 'The Magical Forest',
      sproutDescription: 'Skip through a glowing forest and find friendly animals!',
      youngTitle: 'The Glowing Jungle',
      youngDescription:
          'A magical jungle where the trees and flowers glow in pretty colors!',
      youngConflictHook:
          'Help the jungle animals find their favorite glowing flowers for a party!',
      youngWorldBible:
          'A jungle where all the plants glow like night-lights! Trees shine green and blue, flowers glow pink and orange. If you whisper nice things to a plant, it glows even brighter! Friendly glowing frogs, sparkly monkeys, and singing birds live here. A really big magic tree in the middle keeps everything glowing. The rivers sparkle like glitter water.',
      matureTitle: 'The Bioluminescent Depths',
      matureDescription:
          'A rainforest where every organism pulses with living light—and something hunts in the dark.',
      matureConflictHook:
          'A parasitic darkness is consuming the light. Track it to its source before it spreads.',
      matureWorldBible:
          'A closed-canopy megaforest where bioluminescence has replaced photosynthesis as the primary energy cycle. The ecosystem runs on light-exchange — organisms trade luminous energy through root networks and airborne spores. The Nexus Tree, a kilometres-wide neural hub, processes the forest\'s collective consciousness. Apex predators are shadow-stalkers — creatures that absorb light rather than emit it, creating zones of absolute darkness. The jungle\'s whisper-network carries data like a biological internet. Human-equivalent intelligence exists in the Elder Groves — collectives of ancient trees that debate, remember, and scheme.',
      creatorTitle: 'The Part of You That Glows',
      creatorThematicQuestion: "What part of you is waiting to be seen?",
      adultTitle: 'The Light That Waits',
      adultDescription:
          'In a forest that runs on light, something in you has been waiting in the dark to be seen.',
      sproutIllustration: 'assets/images/ui/sprout/tiles/forest.webp',
      youngBandSceneId: 'enchanted_forest',
      olderBandSceneId: 'deep_archive',
      residents: [
        SceneResident(
          name: 'Lumi',
          whatTheyAre:
              'a tiny tree frog whose glow grows brighter whenever someone whispers something kind',
          personality: 'shy at first, then delighted; croaks back every kind word',
          sproutWhatTheyAre: 'a tiny frog who glows like a night-light',
          sproutPersonality: 'shy and sweet; glows extra bright when you smile',
          matureWhatTheyAre:
              'a luminous tree frog who carries messages along the jungle\'s whisper-network',
          maturePersonality: 'watchful and brave in the dark; never forgets a kindness',
        ),
        SceneResident(
          name: 'Zuzu',
          whatTheyAre: 'a silk-wing parrot who repeats the whispers she hears',
          personality:
              'chatty and loyal; can\'t keep a secret, but never repeats an unkind word',
          matureName: 'the Elder Grove',
          matureWhatTheyAre:
              'a circle of ancient trees that remember everything the jungle has ever whispered',
          maturePersonality:
              'slow, patient and wise; they speak rarely, and only to someone willing to wait',
        ),
      ],
    ),
    ScenarioCard(
      id: 'crystal_cavern',
      emoji: '💎',
      title: 'The Crystal Cavern of Echoes',
      illustration: 'images/scenarios/sparkle_cave.webp',
      description:
          'A cave where echoes steal voices if you are too loud. Speak in whispers!',
      adventurerDescription:
          'Echoes steal voices here, so speak in whispers.',
      conflictHook:
          'The Echo-King has borrowed your friend\'s voice, and you need a clever riddle to get it back.',
      sensoryPalette:
          'Glittering walls, dripping water sounds, cool smooth stone underfoot.',
      category: 'Magical Worlds',
      worldBible:
          'An enormous underground cavern system with chambers of crystals in every colour — amethyst cathedrals, emerald grottos, diamond corridors. Sound behaves magically here: whispers travel for miles, shouts become solid shapes, singing creates temporary light bridges. The Echo-King is a crystal golem who collects beautiful sounds and stores them in singing crystals. Friendly cave creatures include echo-bats (repeat the last nice thing said), crystal snails (leave trails of gemstone dust), and glow-worms that spell words on the ceiling. Underground lakes reflect everything upside-down, showing the hidden truth of whatever you ask. The only rule: be gentle with your voice, because loud sounds crack the crystals.',
      sproutTitle: 'Under the Sea!',
      sproutDescription: 'Swim with colorful fish and make friends under the waves!',
      youngTitle: 'Cave Full of Crystals',
      youngDescription:
          'A sparkly cave full of shiny crystals that make beautiful music!',
      youngConflictHook:
          'Help the crystals learn a new song to play for their friends!',
      youngWorldBible:
          'A big sparkly cave with crystals everywhere — purple ones, green ones, shiny clear ones! When you whisper, the cave whispers back in a friendly way. When you sing, the crystals glow and make music. Cute little crystal snails leave sparkly trails, and friendly bats repeat nice words. There are underground pools that shimmer like magic mirrors. The Crystal King is a big friendly crystal who loves collecting pretty sounds.',
      matureTitle: 'The Resonance Caverns',
      matureDescription:
          'Crystalline formations amplify thoughts into reality. Be careful what you think.',
      matureConflictHook:
          'Someone\'s nightmare is echoing through the caves, manifesting as something real.',
      matureWorldBible:
          'A vast subterranean crystal network where sound frequencies interact with crystalline structures to manipulate matter. The caverns operate on resonance physics — specific tonal frequencies unlock passages, reshape walls, or summon stored memories from crystal archives. The Echo Sovereign is an ancient AI-like consciousness distributed across the crystal lattice, cataloguing every sound ever uttered underground. The deeper you go, the more the crystals respond to thought rather than voice, eventually manifesting emotions as tangible constructs. This is both powerful and dangerous — uncontrolled fear creates shadow-creatures, while focused calm can reshape the caverns themselves.',
      creatorTitle: 'The Echo Inside',
      creatorThematicQuestion: "What have you been telling yourself?",
      adultTitle: 'What Echoes Back',
      adultDescription:
          'The caverns return whatever you bring them. Listen to what your own voice has been saying.',
      adultIllustration: 'assets/images/scenarios/adult/crystal_cavern.webp',
      sproutIllustration: 'assets/images/ui/sprout/tiles/ocean.webp',
      youngBandSceneId: 'ocean_depths',
      olderBandSceneId: 'deep_archive',
      residents: [
        SceneResident(
          name: 'Glimmer',
          whatTheyAre: 'a crystal snail who leaves a trail of sparkling gemstone dust',
          personality: 'slow, gentle and never lost; loves a soft whisper',
          sproutWhatTheyAre: 'a tiny snail who leaves a glittery trail',
          sproutPersonality: 'shy and sweet; giggles at whispers',
          matureWhatTheyAre:
              'an old crystal snail whose gemstone trail maps every tunnel in the caverns',
          maturePersonality: 'wry, unhurried and loyal; always knows the way back',
        ),
        SceneResident(
          name: 'Pip',
          whatTheyAre: 'an echo-bat who repeats the last nice thing it heard',
          personality: 'chatty and curious; squeaks a warning near loose crystals',
          matureWhatTheyAre:
              'an echo-bat that remembers every voice that ever passed through the caves',
          maturePersonality:
              'talkative, curious and protective of anyone who keeps their voice gentle',
        ),
      ],
    ),
    ScenarioCard(
      id: 'storm_chaser_sky',
      emoji: '☁️',
      title: "The Storm-Chaser's Sky Fortress",
      illustration: 'images/scenarios/cloud_castle.webp',
      description:
          'A floating fortress racing through a sea of lightning clouds!',
      conflictHook:
          'The steering wheel of the Sky Fortress is stuck in a giant cloud-whirlpool.',
      sensoryPalette:
          'Deep thunder rumbles, the smell of ozone, static tingles in the air.',
      category: 'Magical Worlds',
      worldBible:
          'A massive airborne fortress built from cloudstone and bronze, sailing through an endless sky filled with storm-clouds, rainbows, and floating islands. The fortress has sails made of woven lightning, a helm that steers by singing, and rooms that rearrange when the wind changes. Crew includes sky-sailors, weather-weavers (who knit clouds into useful shapes), and storm-dancers who redirect lightning. Sky wildlife: thunder-whales that breach through clouds, spark-finches that nest in lightning rods, and cloud-sheep whose wool is literally fog. Below the clouds, the ground is a distant memory. Navigation uses constellation maps that only appear during storms.',
      sproutTitle: 'The Fluffy Cloud Castle',
      sproutDescription: 'Bounce on soft clouds and play in a cozy castle in the sky!',
      youngTitle: 'Candy Cloud Castle',
      youngDescription:
          'A fluffy castle in the clouds made of cotton candy and rainbows!',
      youngConflictHook:
          'The cloud castle needs more colors - help paint the rainbow bridge!',
      youngWorldBible:
          'A fluffy castle floating in the sky made of cotton-candy clouds, rainbow bridges, and sparkly rain. Friendly cloud-sheep bounce around like pillows. Little birds that sparkle fly between the towers. You can slide down rainbows and bounce on cloud trampolines. The wind is gentle and warm and smells like candy floss. Everything is soft and safe — if you fall, a cloud catches you!',
      matureTitle: 'The Stormrunner Citadel',
      matureDescription:
          'A rogue airship racing through supercell storms, outrunning something worse than lightning.',
      matureConflictHook:
          'The engines are failing and a rival faction is closing in. Fight or flight—you decide.',
      matureWorldBible:
          'A militarised sky-citadel — part aircraft carrier, part floating city — navigating a perpetual superstorm belt that encircles the planet. The storm belt is both barrier and resource: its lightning powers the citadel\'s engines, but its winds can shred unshielded hulls. The crew operates under a strict chain of command with storm-runner scouts, tactical navigators, and combat weather-shapers who weaponise atmospheric conditions. Rival sky-nations compete for storm-corridor control. The citadel\'s greatest secret: its core contains a captured storm-entity, a sentient weather phenomenon that powers everything but yearns for freedom.',
      // Adventure scenario — matureTitle works for 13-14; no distinct framing needed.
      creatorTitle: null,
      creatorThematicQuestion: "What storm are you running from?",
      adultTitle: 'The Storm You\'ve Been Feeding',
      adultDescription:
          'The citadel runs on a captured storm. The longer you hold it, the more it becomes yours.',
      sproutIllustration: 'assets/images/ui/sprout/tiles/castle.webp',
      youngBandSceneId: 'cloud_castle',
      olderBandSceneId: 'orbital_station',
      residents: [
        SceneResident(
          name: 'Puff',
          whatTheyAre: 'a cloud-sheep whose wool is soft, cool fog',
          personality: 'bouncy and cuddly; always ready to cushion a fall',
          sproutWhatTheyAre: 'a bouncy sheep made of fluffy cloud',
          sproutPersonality: 'silly and snuggly; catches anyone who tumbles',
          matureWhatTheyAre:
              'a cloud-sheep the crew keeps aboard, whose fog-wool cushions hard landings',
          maturePersonality:
              'unbothered by any storm; leans against whoever looks most worried',
        ),
        SceneResident(
          name: 'Wren',
          whatTheyAre:
              'the fortress\'s weather-weaver, who knits clouds into useful shapes',
          personality: 'cheerful and unflappable, even in a thunderstorm',
          matureWhatTheyAre:
              'the citadel\'s storm-navigator, who reads lightning like a map',
          maturePersonality:
              'dry-humoured, steady under pressure, and fiercely loyal to the crew',
        ),
      ],
    ),
    ScenarioCard(
      id: 'vanishing_colors',
      emoji: '🌈',
      title: 'The Land of Vanishing Colors',
      illustration: 'images/scenarios/rainbow_land.webp',
      description:
          'Someone is erasing the world! Use your magic to paint it back to life.',
      adventurerDescription:
          'Someone is erasing the world — paint it back to life!',
      conflictHook:
          'The Great Eraser is turning everything gray, and only your creativity can stop it.',
      sensoryPalette:
          'Shimmering air, the smell of wet paint, smooth canvas textures.',
      category: 'Magical Worlds',
      worldBible:
          'A world that looks like a living painting — rolling hills of brushstroke grass, skies layered in watercolour gradients, rivers of liquid pigment. Colour is the life-force here: when a flower loses its colour, it wilts; when a creature turns grey, it falls asleep. The Great Eraser is a fog-like entity that absorbs colour and leaves monochrome in its wake. Allies include the Paint Sprites (tiny beings that each carry one colour), the Palette Guardian (a wise rainbow tortoise), and Brushstroke Birds that trail colour behind them as they fly. The hero can restore colour through creative acts — painting, singing, dancing, telling stories. Each restored colour brings back a sense: red returns warmth, blue returns sound, yellow returns smell, green returns taste. THE JELLO ROAD: The main road through this land is paved in solid rainbow gelatin. In dry weather it is firm and springy, with a satisfying bounce underfoot — like walking on the world\'s bounciest trampoline. When it rains, the surface turns frictionless and slick, becoming a wild slip-and-slide (fast travel, zero control). After the rain stops, the road goes through a sticky phase — anything on it gets gently held in place for a minute while it sets — before firming back up. Locals know to read the road like weather: bounce means go, slide means hang on, sticky means wait.',
      sproutTitle: 'Rainbow World',
      sproutDescription: 'A yummy world full of rainbows, sweets, and happy surprises!',
      youngTitle: 'Rainbow World',
      youngDescription:
          'A magical land full of rainbows, colors, and happy surprises!',
      youngConflictHook:
          'Help your friends find all the colors of the rainbow for a big celebration!',
      youngWorldBible:
          'A happy land where everything is made of colours — the grass is crayon-green, the sky is painted blue, and the rivers are sparkly rainbow water. Cute little Paint Sprites carry buckets of colour. A friendly rainbow turtle helps everyone stay colourful. Birds fly and leave pretty colour trails behind them. When something loses its colour and turns grey, it falls asleep — but you can wake it up by painting it, singing to it, or giving it a hug! THE JELLO ROAD: The road through Rainbow World is made of real bouncy jello! It\'s springy and fun to hop on when it\'s dry. When it rains, it turns into a slippery slip-and-slide and everyone goes zooming! But once the rain stops, it gets sticky for a little while — if you step on it you get stuck like a frog on a leaf until it dries! Then it goes bouncy again.',
      matureTitle: 'The Fading Realm',
      matureDescription:
          'Reality itself is being unmade. Every hour, more of the world turns to static.',
      matureConflictHook:
          'The Void is sentient, and it wants to consume everything. You\'re the last line of defense.',
      matureWorldBible:
          'A dimension where perception literally shapes reality — colour, sound, and texture are manifestations of collective consciousness. The Entropy (called "the Eraser" by younger inhabitants) is a natural force of creative decay, accelerated by despair and apathy. As regions lose colour, they don\'t just go grey — they lose dimensional complexity, flattening into 2D, then 1D, then nothing. Resistance comes through authentic creative expression, not just art but genuine emotional honesty. The Chromatists are a resistance movement who\'ve learned to weaponise creativity, but they\'re fractured by debate: fight the Entropy or accept it as a natural cycle? The hero must navigate both the external threat and the philosophical divide. THE JELLO ROAD: The primary artery of this realm is the Chromatic Causeway — a road paved in solid pigment-gelatin that shifts state with the weather. Dry: firm and springy, each footfall sending up a small chromatic ripple. Rain: instantly frictionless, a mirror-smooth slide that moves people whether they want to move or not. Post-rain: a brief adhesive window where the surface grips everything touching it — creatures, objects, secrets — before releasing as it sets. The Causeway is both infrastructure and metaphor: the Chromatists say the road reflects the realm\'s emotional state. A sticky road means something is holding on. A sliding road means something is out of control. A bouncy road means the world is still alive.',
      creatorTitle: 'When Everything Fades',
      creatorThematicQuestion: "What would you save if everything faded?",
      adultTitle: 'When Meaning Dissolves',
      adultDescription:
          'Reality flattens as the colour drains away. What is worth holding onto when everything fades?',
      adultIllustration: 'assets/images/scenarios/adult/vanishing_colors.webp',
      sproutIllustration: 'assets/images/ui/sprout/tiles/candy_land.webp',
      youngBandSceneId: 'cloud_castle',
      olderBandSceneId: 'ruined_citadel',
      residents: [
        SceneResident(
          name: 'the Palette Guardian',
          whatTheyAre: 'a wise old tortoise with a rainbow-striped shell',
          personality: 'patient and kind; never hurries, and always has time for a hello',
          sproutName: 'the Rainbow Turtle',
          sproutWhatTheyAre: 'a slow, smiley turtle with a rainbow shell',
          sproutPersonality: 'gentle and cosy; loves slow walks and big hugs',
          matureWhatTheyAre:
              'an ancient tortoise whose shell holds every colour the realm has lost and found',
          maturePersonality:
              'unhurried and kind; remembers what most have forgotten, and says it gently',
        ),
        SceneResident(
          name: 'Dab',
          whatTheyAre: 'a Paint Sprite, a tiny winged being who carries the colour sky-blue',
          personality: 'bubbly and brave for their size; zips ahead, then waits for you',
          matureName: 'Ochre',
          matureWhatTheyAre:
              'a soft-spoken Chromatist painter who restores the realm one brushstroke at a time',
          maturePersonality:
              'quietly hopeful; believes gentleness works better than fighting',
        ),
      ],
    ),

    // --- REAL-LIFE HEROES ---
    ScenarioCard(
      id: 'brave_friend',
      emoji: '🤝',
      title: 'The Brave Friend',
      illustration: 'images/scenarios/making_friends.webp',
      description: 'Learning to say hello and join in the fun with new people.',
      conflictHook:
          'A group of kids is playing a fun game, but asking to join feels like climbing a giant mountain.',
      sensoryPalette:
          'Happy laughter, the sound of running feet, the smell of fresh cut grass.',
      category: 'Real-Life Heroes',
      worldBible:
          'A realistic neighbourhood setting — a sunny park with a big playground, a grassy field, benches under shady trees, and paths winding between gardens. A group of kids is already playing together. The park feels welcoming but the hero feels like an outsider looking in. Small magical touches: a friendly dog that nudges the hero forward, a ball that rolls their way as an invitation, a butterfly that lands on their shoulder for courage. The emotional landscape is the real terrain — the "mountain" of shyness, the "bridge" of a first hello, the "victory flag" of being included. Every brave step forward makes the world literally a little brighter and more colourful.',
      youngTitle: 'Making a New Friend',
      youngDescription:
          'Saying hello is the first step to a big new adventure!',
      youngConflictHook: 'Let\'s find a fun way to say "Hi" and play together!',
      youngWorldBible:
          'A sunny park with swings, slides, and a big sandpit. Other children are playing and laughing. The hero watches from a bench, feeling a bit shy. A friendly puppy comes over and wags its tail. A ball rolls to the hero\'s feet — someone waves and smiles. Each brave thing the hero does makes the sun shine a tiny bit brighter and flowers pop up in the grass. Saying "hello" is the magic word that opens the gate to fun!',
      matureTitle: 'Breaking the Ice',
      matureDescription:
          'Navigating social dynamics and finding your crew when everyone else already has one.',
      matureConflictHook:
          'The group seems tight-knit and you\'re the outsider. How do you find your way in?',
      matureWorldBible:
          'A realistic school or community setting — hallways, lunch tables, after-school hangouts. Social groups are already established with their own codes, jokes, and history. The hero is new or newly alone, reading the room and looking for an in. No magic here — just the real, raw mechanics of social navigation: finding common ground, risking rejection, learning that vulnerability is strength. The "quest" is internal: overcoming the voice that says "they don\'t want you here" and finding the courage to show up authentically. Success isn\'t instant popularity — it\'s one real conversation, one genuine laugh, one person who says "sit with us."',
      creatorTitle: 'Showing Up',
      creatorThematicQuestion: "What does it cost you to show up?",
      adultTitle: 'The Cost of Showing Up',
      adultDescription:
          'Everyone already has their people. Showing up as yourself is the risk no one warns you about.',
      residents: [
        SceneResident(
          name: 'Waffles',
          whatTheyAre: 'a scruffy, friendly dog who lives in a house beside the park',
          personality: 'waggy and gentle; nudges shy kids toward the fun',
          matureName: 'Ms. Reyes',
          matureWhatTheyAre:
              'the school librarian, who keeps a quiet corner open at lunch',
          maturePersonality:
              'warm and unfussy; notices who is sitting alone without making a big deal of it',
        ),
        SceneResident(
          name: 'Jules',
          whatTheyAre: 'a kid who runs the big four-square game at the park',
          personality: 'loud, funny and quick to wave a newcomer in',
          matureWhatTheyAre: 'a classmate who runs the lunchtime card game',
          maturePersonality:
              'funny, a little chaotic, and always making room at the table',
        ),
      ],
    ),
    ScenarioCard(
      id: 'standing_tall',
      emoji: '🛡️',
      title: 'Standing Tall',
      illustration: 'images/scenarios/confidence.webp',
      description:
          'When someone is being mean, your heart is your strongest shield.',
      conflictHook:
          'A playground shadow is making everyone feel small. It\'s time to find your voice.',
      sensoryPalette:
          'Deep steady breaths, the feeling of solid ground, a warm glow in your chest.',
      category: 'Real-Life Heroes',
      worldBible:
          'A school playground where a bully (portrayed as a growing shadow, never a named villain) is making other kids feel small — literally, in the story world, unkind words cause kids to shrink. The hero discovers their inner strength manifests as a warm golden glow from the chest — the brighter it glows, the taller they stand. Allies: a quiet friend who\'s been shrunk and needs encouragement, a teacher who notices but wants the hero to try first. The bully-shadow shrinks when confronted calmly and firmly — it feeds on fear and starves on courage. Resolution is never violence; it\'s boundary-setting, seeking help, and solidarity. The hero learns: standing up doesn\'t mean standing alone.',
      youngTitle: 'The Brave Heart',
      youngDescription:
          'You are strong and kind, even when things feel a little scary.',
      youngConflictHook: 'Use your kind words to stand tall and be a hero!',
      youngWorldBible:
          'A playground where a grumpy shadow is making the other kids feel small and sad. But the hero has a special warm glow in their tummy that gets brighter when they are brave! When the hero says kind, strong words like "Stop, that\'s not nice!" the shadow gets smaller and smaller. A quiet friend needs help being brave too. Together they stand tall, and the shadow puffs away like smoke. Being brave means using your words and asking a grown-up for help.',
      matureTitle: 'Standing Your Ground',
      matureDescription:
          'Dealing with someone who\'s giving you a hard time without losing yourself.',
      matureConflictHook:
          'They\'re testing you in front of everyone. Walk away or face them down?',
      matureWorldBible:
          'A realistic school setting where social aggression takes many forms — public humiliation, exclusion, rumour-spreading, or direct confrontation. The story explores the internal battle: the urge to retaliate vs. the strength of composure, the fear of being seen as weak vs. the courage of walking away, the temptation to become what you hate. No magical solutions — the hero navigates with real strategies: documenting incidents, building alliances, setting firm boundaries, knowing when to involve adults. The "victory" is nuanced: the bully may not transform, but the hero reclaims their power and self-respect.',
      creatorTitle: 'Who You Are Under Pressure',
      creatorThematicQuestion: "Who are you when no one's watching?",
      adultTitle: 'Holding the Line',
      adultDescription:
          'Holding your ground without losing yourself — or becoming what you are standing against.',
      residents: [
        SceneResident(
          name: 'Coach Bea',
          whatTheyAre: 'the teacher on playground duty',
          personality:
              'calm and fair; lets kids try first, and always comes when asked',
          matureWhatTheyAre: 'the PE teacher most students actually trust',
          maturePersonality:
              'direct and fair; on your side without taking over',
        ),
        SceneResident(
          name: 'Rosa',
          whatTheyAre: 'a quiet kid who has been made to feel small',
          personality: 'shy and thoughtful; brave once someone stands beside her',
          matureWhatTheyAre:
              'a quiet classmate who has been on the receiving end too',
          maturePersonality:
              'observant and dry-witted; slow to trust, steady once she does',
        ),
      ],
    ),
    ScenarioCard(
      id: 'big_feelings_quest',
      emoji: '🌊',
      title: 'Life Quest',
      illustration: 'images/scenarios/feelings_quest.webp',
      description:
          'Riding the waves of being worried or mad without getting swept away.',
      adventurerDescription:
          'Big feelings: ride worry and anger like waves.',
      conflictHook:
          'A giant storm-cloud of "Mad" has arrived. Can you find the calm center?',
      sensoryPalette:
          'Swirling clouds, rumbly tummy feelings, the cool touch of a breeze.',
      category: 'Real-Life Heroes',
      sproutTitle: 'Big Feelings',
      worldBible:
          'An inner landscape where emotions are weather and terrain. Anger is a rumbling volcano, worry is a foggy maze, sadness is a rainy valley, joy is a sunlit meadow. The hero travels through their own emotional world, learning that every feeling has a place and a purpose. The Feeling Guides are friendly creatures: a calm turtle for breathing exercises, a brave lion for facing fears, a gentle rain-cloud that shows crying is okay. The "calm centre" is a peaceful lake at the heart of the landscape where all weather is visible but none is overwhelming. The hero learns tools at each stop: belly breathing at the volcano, grounding at the maze, self-compassion at the valley. Resolution: feelings aren\'t enemies to defeat but weather to navigate.',
      youngTitle: 'Life Quest',
      youngDescription:
          'Feelings come and go like the wind. You can be the boss of your clouds!',
      youngConflictHook:
          'Let\'s find our happy sunshine after the rainy clouds pass by.',
      youngWorldBible:
          'A land inside your heart where feelings are like weather! When you\'re mad, there\'s a grumbly little volcano that puffs red clouds. When you\'re sad, gentle rain falls. When you\'re scared, there\'s a foggy path. But in the middle is a beautiful calm pond where you can sit and breathe. Friendly helpers are there: a slow-breathing turtle, a brave little lion, and a cuddly rain-cloud. They show you that all feelings are okay, and they all pass like clouds in the sky. Taking big breaths is the magic that clears the sky!',
      matureTitle: 'Riding the Storm',
      matureDescription:
          'Managing anxiety and anger when everything feels out of control.',
      matureConflictHook:
          'The pressure is building and you\'re about to snap. How do you keep it together?',
      matureWorldBible:
          'A psychological landscape rendered as a realistic internal world — the hero navigates their own emotional architecture. Anxiety manifests as a labyrinth with walls that close in; anger as a pressure cooker reaching critical; sadness as gravity that makes every step exhausting. No cute metaphors — the feelings are raw and recognisable. The hero learns evidence-based coping techniques woven naturally into the narrative: cognitive reframing, grounding (5-4-3-2-1 senses), emotional regulation through physical movement, and the power of naming what you feel. The "calm centre" isn\'t happiness — it\'s equanimity, the ability to hold difficult emotions without being controlled by them. The story validates that struggling is normal and seeking help is strength.',
      creatorTitle: 'The Feeling That Won\'t Let Go',
      creatorThematicQuestion: "What feeling runs your life right now?",
      adultTitle: 'Sitting With It',
      adultDescription:
          'The inner landscape was never a storm to conquer. The work is sitting on the bank without needing it to change.',
      adultIllustration: 'assets/images/scenarios/adult/big_feelings_quest.webp',
      adultWorldBible:
          'The inner landscape is not a storm to be conquered — it never was. The terrain is built from every feeling that was swallowed, every rage that had nowhere to go, every grief that got called overreacting. The Feeling Keepers here are not therapists or guides; they are the feelings themselves, grown large from years of being ignored. Anxiety has built an elaborate city. Grief has become a body of water with no clear shore. The work is not to drain the lake or demolish the city — it is to sit on the bank without needing it to be different. Each evidence-based coping technique has a physical form here, a place you can return to. But the portal home opens only when you stop trying to find it.',
      adultThematicQuestion: "What are you trying not to feel right now?",
      residents: [
        SceneResident(
          name: 'Moss',
          whatTheyAre:
              'a calm old turtle who lives by the still lake at the centre of the land',
          personality: 'gentle and quiet; always ready to breathe slowly together',
          sproutName: 'the Calm Turtle',
          sproutWhatTheyAre: 'a slow, sleepy turtle who sits by a calm pond',
          sproutPersonality: 'soft and cosy; takes big, slow breaths with you',
          matureWhatTheyAre:
              'an unhurried old turtle on the lakeshore who never tells anyone how to feel',
          maturePersonality:
              'steady and unbothered by storms; listens far more than it speaks',
        ),
        SceneResident(
          name: 'Drizzle',
          whatTheyAre:
              'a gentle rain-cloud who drifts close when someone feels sad',
          personality: 'soft-spoken and kind; shows that crying is okay',
          matureWhatTheyAre:
              'a rain-cloud that settles over the valley whenever it gets heavy',
          maturePersonality: 'honest about sadness and never in a hurry to chase it away',
        ),
      ],
    ),
    ScenarioCard(
      id: 'change_is_coming',
      emoji: '🦋',
      title: 'Change is Coming!',
      illustration: 'images/scenarios/transitions.webp',
      description:
          'Moving to a new house or starting a new school is a cocoon turning into a butterfly.',
      conflictHook:
          'Everything is packed in boxes, and the new place feels like a mysterious planet.',
      sensoryPalette:
          'Rustling paper, the smell of new paint, the echo of an empty room.',
      category: 'Real-Life Heroes',
      worldBible:
          'A story that transitions between two worlds — the familiar old place (warm, detailed, full of memories rendered as golden snapshots) and the unknown new place (exciting but overwhelming, full of empty spaces that slowly fill with new experiences). The hero carries a Memory Box (metaphorical or literal) with treasures from before. Each new experience in the new place adds something to the box rather than replacing what was there. Friendly helpers: a neighbourhood cat who knows all the secrets of the new area, a moving-box that refuses to stay packed (comic relief), a window that shows the old room at sunset. The message: you don\'t lose who you were — you add who you\'re becoming.',
      youngTitle: 'Something New!',
      youngDescription:
          'A new school or a new house is a exciting mystery waiting for you!',
      youngConflictHook:
          'Let\'s find all the fun things hidden in our new adventure!',
      youngWorldBible:
          'The hero is in a new place — maybe a new house or a new school. It feels big and different and a little bit scary. But there are surprises everywhere! A friendly cat shows them around. Boxes from the old house have favourite toys inside — like treasure chests! Each room or corner of the new place has something fun waiting to be discovered. The old place isn\'t gone — it\'s in the hero\'s heart, like a warm hug they carry with them. And the new place is becoming home, one happy moment at a time.',
      matureTitle: 'Unknown Territory',
      matureDescription:
          'Starting over when everything familiar is gone and nobody knows who you are.',
      matureConflictHook:
          'New school, new rules, new people. Do you reinvent yourself or stay true to who you were?',
      matureWorldBible:
          'A grounded, realistic story about displacement — new city, new school, zero social capital. The hero grapples with identity: the freedom and terror of being unknown. Do you perform a new version of yourself or risk showing the real one? The old life exists through phone screens and fading group chats that slowly go quiet. The new environment has its own culture, slang, and social hierarchies to decode. No instant fixes — the story follows the slow, authentic process of planting roots: the first awkward lunch alone, the first genuine conversation, the first time the new place feels less foreign. The message: home isn\'t a place, it\'s a feeling you rebuild.',
      creatorTitle: 'Leaving the Person You Were',
      creatorThematicQuestion: "What part of yourself are you leaving behind?",
      adultTitle: 'Starting Over',
      adultDescription:
          'Everything familiar is gone and no one here knows your name. Home is something you rebuild.',
      residents: [
        SceneResident(
          name: 'Marmalade',
          whatTheyAre:
              'a ginger neighbourhood cat who knows every secret corner of the new place',
          personality: 'curious and unbothered; a great tour guide, on its own schedule',
          matureWhatTheyAre:
              'a ginger cat who has adopted the new building\'s stairwell',
          maturePersonality:
              'aloof until it decides you are worth it, then quietly always around',
        ),
        SceneResident(
          name: 'Mr. Haddad',
          whatTheyAre: 'the neighbour next door, who waters tomatoes over the fence',
          personality: 'chatty and kind; always has a story about the street',
          maturePersonality:
              'friendly without prying; remembers what it was like to be new here',
        ),
      ],
    ),
    ScenarioCard(
      id: 'safe_space',
      emoji: '✨',
      title: 'Imagine It',
      illustration: 'images/scenarios/safe_space.webp',
      description:
          'Dream up any world you want. Tell us where your adventure should take place and we\'ll bring it to life.',
      conflictHook:
          'You choose the setting — anywhere your imagination can reach. We\'ll weave a story around it.',
      sensoryPalette:
          'Soft cushions, warm glowing lights, the gentle sound of wind chimes.',
      category: 'Real-Life Heroes',
      featured: true,
      worldBible:
          'Draw inspiration from the child\'s description and bring their ideas to life with rich sensory detail. If they give a brief description, expand it with warm, imaginative touches. If they give a detailed description, honour its spirit faithfully. Always maintain internal consistency with the world the child has imagined. Keep all content age-appropriate and safe.',
      youngTitle: 'Make One Up!',
      youngDescription:
          'What magical place do you want to visit? Tell us and we\'ll go there!',
      youngConflictHook:
          'Anywhere you want — a candy castle, a space station, a rainbow mountain. You decide!',
      youngWorldBible:
          'Whatever the child describes, build it with simple, warm, safe details. Keep it bright, friendly, and full of wonder. Add friendly animals and cozy touches. Nothing scary, nothing too complex. If they say "a castle," make it a friendly castle with nice people inside.',
      matureTitle: 'Imagine It',
      matureDescription:
          'Your story, your world. Describe the setting and we\'ll build the adventure around it.',
      matureConflictHook:
          'Any place, any atmosphere, any vibe. Set the scene and we\'ll do the rest.',
      matureWorldBible:
          'Draw deeply on the user\'s creative vision. Build the world with sophisticated detail, internal logic, and atmospheric depth appropriate to whatever they describe. If they give a genre (sci-fi, fantasy, realistic), lean into its conventions. Add complexity, moral ambiguity, and stakes appropriate to their age. Keep all content appropriate for the user\'s age band.',
      // The title is intentionally shared — "Imagine It" resonates equally well at 13-14.
      creatorTitle: null,
      adultIllustration: 'assets/images/scenarios/adult/imagine_it.webp',
    ),
    // --- ADVENTURER+ EXCLUSIVE ---
    ScenarioCard(
      id: 'midnight_mystery',
      emoji: '🔍',
      title: 'The Midnight Mystery',
      illustration: 'images/scenarios/mystery.webp',
      description:
          'Something has gone missing and only you can piece together the clues before dawn.',
      conflictHook:
          'The clues lead somewhere unexpected — and the clock is ticking.',
      sensoryPalette:
          'Hushed voices, the scratch of a pen on paper, dim lamplight, the smell of old books.',
      category: 'Magical Worlds',
      minBand: AgeBand.adventurer,
      worldBible:
          'A richly detailed mystery world — part noir, part adventure. A grand old building (manor, library, museum, school) at night holds a secret. Clues are scattered: a torn letter, a muddy footprint, an alibi that doesn\'t add up. The hero is the only detective. Each clue reveals a layer of the truth. Suspects have motives but none are purely villainous — the real culprit made a mistake, not a crime. The investigation teaches logical deduction, attention to detail, and that truth is rarely simple. Resolution: the hero exposes the truth in a satisfying reveal, choosing mercy over punishment.',
      matureTitle: 'The Unsolved Case',
      matureDescription:
          'Every witness is hiding something. The truth is buried — and dangerous.',
      matureConflictHook:
          'The evidence points to someone you trust. Do you follow the facts wherever they lead?',
      matureWorldBible:
          'A morally complex mystery where the solution is uncomfortable. The case involves real stakes — reputation, relationships, someone\'s future. The hero must weigh justice against loyalty, truth against kindness. Evidence contradicts itself; witnesses lie for understandable reasons. The investigation requires reading people as much as reading clues. The "villain" is sympathetic — driven by fear, love, or desperation rather than malice. Resolution is ambiguous: the hero discovers the full truth and must decide what to do with it, with no easy answer provided.',
      creatorTitle: "The Truth You Don't Want to Find",
      creatorThematicQuestion: "What truth are you afraid to follow?",
      adultTitle: 'Every Answer Costs Something',
      adultDescription:
          'Every witness is hiding something, and the truth, once found, cannot be returned.',
      residents: [
        SceneResident(
          name: 'Mr. Finch',
          whatTheyAre:
              'the old night caretaker who knows every creaky stair of the building',
          personality: 'kindly and a bit absent-minded; full of half-remembered clues',
          maturePersonality:
              'kind and observant; knows more than he says, and says it only when asked straight',
        ),
        SceneResident(
          name: 'Inkwell',
          whatTheyAre: 'a black cat who prowls the halls at night',
          personality: 'aloof and watchful; always somewhere interesting',
        ),
      ],
    ),
    ScenarioCard(
      id: 'survival_island',
      emoji: '🏝️',
      title: "Survival Island",
      illustration: 'images/scenarios/survival.webp',
      description:
          'Stranded somewhere wild, you must use your wits and grit to find a way through.',
      conflictHook:
          'Resources are limited. Every choice matters. Can you make it out?',
      sensoryPalette:
          'Salt air, rustling leaves, the crackle of a fire, the ache of tired muscles.',
      category: 'Magical Worlds',
      minBand: AgeBand.adventurer,
      worldBible:
          'A survival scenario set on a lush island, a dense forest, or an isolated wilderness. The hero has limited supplies and must prioritise: shelter, water, fire, food, signal. The environment is challenging but not hostile — it rewards patience and problem-solving over brute force. Wildlife is realistic, weather shifts, and each day brings new challenges. A secondary goal: figure out how you got here and find a way out. The survival skills woven in are real (fire-starting, water collection, navigation by stars, basic first aid). The tone is empowering — hardship as a teacher, not a punishment. Teamwork option: a companion with complementary skills.',
      matureTitle: 'Into the Wild',
      matureDescription:
          'No map. No signal. No rescue coming. Just you, the elements, and your choices.',
      matureConflictHook:
          'Your supplies are gone. Someone is injured. And the weather is turning. What do you do first?',
      matureWorldBible:
          'A grounded, psychologically real survival story. Physical challenges are secondary to mental ones: managing fear, making decisions under pressure, accepting when a plan has failed. The environment is genuinely dangerous — weather, injury, dehydration all have real consequences in the narrative. Moral dilemmas arise: ration the last of the food alone or share? Take a dangerous shortcut or wait for rescue? The story explores the hierarchy of needs — safety, water, food, warmth — and the psychology of survival: the importance of small goals, staying rational, not surrendering to despair. Resolution comes through persistence and ingenuity, not luck.',
      // Survival scenario — matureTitle works for 13-14; no distinct framing needed.
      creatorTitle: null,
      creatorThematicQuestion: "What do you do when there's no one left to help you?",
      adultTitle: 'Only What You Carry',
      adultDescription:
          'No map, no signal, no rescue — only what you carry and what you are willing to do to make it through.',
      residents: [
        SceneResident(
          name: 'Scout',
          whatTheyAre:
              'a clever island crow who watches from the cliffs and drops shiny things near useful spots',
          personality: 'nosy and clever; seems to want you to do well',
        ),
        SceneResident(
          name: 'Old Bristle',
          whatTheyAre:
              'a shaggy wild goat who knows where fresh water trickles from the rocks',
          personality: 'grumpy-looking but harmless; follows anyone who shares',
        ),
      ],
    ),
    // --- SUPERHERO MODE (ages 3-5 / Sprout band) ---
    // Registered so [WizardDataMapper] doesn't choke when wizardData.selectedScenario
    // == 'superhero'. The backend recognizes theme=='superhero' as the special
    // routing key (see backend/main.py /generate-story); the prompt itself is
    // constructed server-side from the costume + power + villain matrix.
    ScenarioCard(
      id: 'superhero',
      emoji: '🦸',
      title: 'Superhero Story',
      // Dedicated flying-hero art (512x512, circle-crop safe). Was the Big
      // Feelings meditation tile — wrong subject and under-res for the Magic
      // Review orb (image-cohesion audit 2026-07-15, P2).
      illustration: 'images/scenarios/superhero_btn.webp',
      description:
          'A superhero adventure where the child is the hero.',
      // Mission-briefing preview line, age-tiered so 9-12 isn't shown the
      // Sprout framing (the actual story is built server-side from the
      // band-specific superhero prompt; this is just the preview blurb).
      conflictHook:
          'A villain with a real motive is causing trouble — you win with cleverness, courage, and heart, never force.',
      youngConflictHook:
          'A silly villain causes mischief; the hero solves it with kindness.',
      matureConflictHook:
          'An antagonist with a genuine grievance forces hard choices — outthink them and reach what they actually need.',
      sensoryPalette:
          'Bright primary colors, the swoosh of a cape, the warm glow of the hero emblem.',
      category: 'Magical Worlds',
      worldBible:
          'A child-sized superhero adventure for ages 3-5. The hero wears a colorful costume with their chosen emblem and may have a cape. The villain is a "silly" mischief-maker — never scary, never violent — who creates a small, solvable problem (mixed-up colors, stuck zippers, missing socks, grumpy clouds). The hero uses their chosen super-power along with kindness, sharing, and gentle words to resolve it. Every story ends with everyone happy and friends.',
      sproutTitle: 'Be a Superhero!',
      sproutDescription: 'Save the day with your superpower!',
    ),
  ];

  static ScenarioCard? getById(String id) {
    try {
      return all.firstWhere((s) => s.id == id);
    } catch (e) {
      return null;
    }
  }
}
