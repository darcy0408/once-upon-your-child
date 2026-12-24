import '../models.dart' show Character;
import '../models/generated_avatar.dart';

/// WizardData - Collects all wizard selections
class WizardData {
  // Step 1: Hero Creator
  String? selectedArchetypeId;
  String? characterId; // To link to existing or saved character
  String characterGender = 'Girl'; // Default, toggleable in Step 1
  Map<String, int> personalitySliders = {
    'energy': 50,
    'sociability': 50,
    'creativity': 50,
    'confidence': 50,
    'empathy': 50,
    'adventurousness': 50,
  };
  String characterName = '';
  int characterAge = 8;
  String favoriteColor = 'Gold'; // Default favorite color
  String selectedHairStyle = '';
  String selectedSkinTone = '';
  String selectedOutfit = '';
  GeneratedAvatar? generatedAvatar; // AI-generated avatar
  String?
      customAvatarPath; // Path to a custom avatar image (local file) for story illustrations
  String?
      selectedCharacterAssetPath; // Flutter asset path of the preset character PNG picked in the carousel

  // Advanced character features
  List<String> fears = [];
  List<String> strengths = [];
  String? comfortItem;

  // Custom Pets & Additional Characters
  List<Map<String, String>> pets = [];
  Map<String, GeneratedAvatar> petAvatars =
      {}; // AI-generated magical pet avatars
  Map<String, String> petPhotos = {}; // Real pet photos: name → base64 jpeg
  List<String> additionalCharacters = [];

  /// Saved heroes (siblings, friends) who join this story as co-heroes,
  /// keyed by name: age, gender, interests, strengths. Lets the story treat
  /// them as real children with their own part, not a bare name.
  Map<String, Map<String, dynamic>> coHeroProfiles = {};

  /// Adult relatives in the story — Premium "whole family" tier.
  /// Each entry: {'name': 'Sarah', 'relation': 'mom'|'dad'|'grandma'|...}.
  /// Treated as supportive adult presence in the prompt — not peers, not villains.
  List<Map<String, String>> adultRelatives = [];

  // Step 2: Feeling Selection
  String? selectedScenario;
  List<String> selectedEmotionChips = [];
  String? selectedFeeling;
  String? selectedTrigger;
  String? selectedBodySignal;
  String? selectedCopingTool;
  String? selectedRepairGoal;
  String? parentHiddenContext;
  String? parentalNote;

  // Step 3: Companion Selector
  List<String> selectedCompanions = [];
  List<String> companionNames = [];
  Map<String, String> companionCustomNames = {}; // id → user's custom name

  // Step 4: Story Settings
  bool rhymeTimeMode = false;
  bool learningToReadMode = false;
  // Limerick Mode (Explorer band): an explicit, named choice that rides the
  // Learning-to-Read pipeline (learningToReadMode is set alongside it) and
  // tells the backend to use the AABBA limerick builder regardless of the
  // age-based default — so a 6-year-old who picks it gets limericks, not the
  // Seuss-style couplets the silent age trigger would choose.
  bool limerickMode = false;
  bool interactiveMode = false;
  bool includeIllustrations = true; // Default to true
  String storyLength = 'standard'; // Options: 'quick', 'standard', 'epic'
  String customElements =
      ''; // Free-form text: "What do you want in your story?"
  String? selectedGenre; // e.g. 'mystery', 'comedy', null = no genre
  String? selectedSparkTool;

  // Guardian Mode / Therapeutic Features
  String? lifeChallenge;

  // Feature 4: Story DNA (parent-authored context behind math gate)
  String? storyDnaContext; // "What's in their world?" chip
  String? storyDnaOutcome; // "What magic would help most?" chip
  String? storyDnaAvoid; // "Any words/topics to avoid?" free text

  // Feature 3: Superpower Profile (child-facing — narrative therapy externalization)
  String? heroSuperpower; // e.g. "Kindness Magic"
  String?
      heroQuest; // e.g. "Making new friends" — maps silently to lifeChallenge

  // Superhero Mode (ages 3-5) — costume customization + selected power.
  // Backend keys: hero_costume_color, hero_cape_style, hero_emblem, hero_power.
  String? heroCostumeColor; // 'red' | 'blue' | 'green' | 'yellow' | 'purple' | 'pink'
  String? heroCapeStyle;    // 'none' | 'matching' | 'rainbow'
  String? heroEmblem;       // 'star' | 'lightning' | 'heart' | 'moon' | 'paw' | 'rainbow'
  String? heroPower;        // one of 8 IDs: super_speed | flying | super_strength |
                            // super_hearing | super_smile | super_hugs | super_whisper | super_sharing
  String? heroCatchphrase;  // optional signature line the hero says at the story
                            // climax (Explorer 6-8 / Adventurer 9-12). Backend key:
                            // hero_catchphrase. Absent = unchanged story behavior.
  // Adolescent "identity" fields (optional, free text from teens). Each is
  // absent = unchanged story behavior, exactly like heroCatchphrase.
  String? heroSecret;       // what the hero hides from people close to them.
                            // Backend key: hero_secret.

  /// Teen "superhero vibe" — which flavour of the 15-17 superhero flow the user
  /// chose on the vibe-chooser screen. 'classic' = aspirational "Be a Hero"
  /// (skips the double-life Identity page + distress mechanic, classic power
  /// copy); 'antihero' = the existing "double life" saga. Null = treated as
  /// antihero everywhere (back-compat: the only pre-existing teen flow was the
  /// antihero one, so a null heroMode must NOT change today's behavior).
  /// Frontend-only for now (Chunk 1) — story tone tuning off heroMode is a
  /// backend follow-up; this field is intentionally not in toJson yet.
  String? heroMode;

  /// MT-296: the wellbeing-distress secret preset offered on the Adolescent
  /// antihero "double life" Identity page. Single source of truth — the costume
  /// screen surfaces the crisis-resources panel inline whenever the saved
  /// [heroSecret] equals this, and the story-result screen surfaces it again at
  /// the end of the story (parity with how Life Quests surface support at the
  /// story's close). Keep this in sync with the preset chip the costume screen
  /// offers.
  static const String distressSecret = "That I'm not okay";

  /// MT-296: true when this story is the Adolescent antihero "double life" run
  /// AND the teen chose the wellbeing-distress secret — the only path that
  /// should surface the crisis-resources panel at the story's end. Mirrors the
  /// costume screen's inline gate. Trimmed to tolerate stored whitespace.
  bool get isAntiheroDistressPath =>
      (heroSecret ?? '').trim() == distressSecret;
  String? heroTell;         // how they give themselves away. Backend key: hero_tell.
  String? heroLine;         // the line they won't cross. Backend key: hero_line.
  String? heroSeenBy;       // who gets to see the real them — the authenticity
                            // counterweight to the concealment fields above.
                            // Backend key: hero_seen_by.
  String? heroPortraitUrl;  // data URI of the AI superhero portrait built from the
                            // child's avatar (Explorer/Adventurer). Null until the
                            // reveal screen generates it; best-effort, never required.
  String? heroNemesisId;    // C4: Adventurer-chosen arch-villain id (key in backend
                            // ADVENTURER_VILLAINS). Null = let the server surprise-pick.
                            // Backend key: hero_nemesis_id.

  // Creator band (12-14): optional reflection prompt from character creation
  String? characterDesire; // e.g. "What does your character want more than anything?"

  /// Returns everything that describes one particular child to its default,
  /// so nothing carries over when the builder moves to a different hero.
  ///
  /// Left alone on purpose: what the story is about and how it is told
  /// (scenario, life challenge, genre, length, rhyme / read-along / pick-a-path
  /// modes, pictures, the free-text wish). Those can be chosen before the
  /// hero, for example by a story pack that opens the builder.
  ///
  /// Name, age, gender, archetype and [characterId] are the caller's job.
  void resetChildSpecific() {
    final fresh = WizardData();
    personalitySliders = fresh.personalitySliders;
    favoriteColor = fresh.favoriteColor;
    selectedHairStyle = fresh.selectedHairStyle;
    selectedSkinTone = fresh.selectedSkinTone;
    selectedOutfit = fresh.selectedOutfit;
    generatedAvatar = null;
    customAvatarPath = null;
    selectedCharacterAssetPath = null;
    fears = [];
    strengths = [];
    comfortItem = null;
    pets = [];
    petAvatars = {};
    petPhotos = {};
    additionalCharacters = [];
    coHeroProfiles = {};
    adultRelatives = [];
    // How this child is feeling, and what a grown-up wrote about them.
    selectedEmotionChips = [];
    selectedFeeling = null;
    selectedTrigger = null;
    selectedBodySignal = null;
    selectedCopingTool = null;
    selectedRepairGoal = null;
    parentHiddenContext = null;
    parentalNote = null;
    storyDnaContext = null;
    storyDnaOutcome = null;
    storyDnaAvoid = null;
    // This child's team and the names they gave it.
    selectedCompanions = [];
    companionNames = [];
    companionCustomNames = {};
    // This child's hero identity.
    heroSuperpower = null;
    heroQuest = null;
    heroCostumeColor = null;
    heroCapeStyle = null;
    heroEmblem = null;
    heroPower = null;
    heroCatchphrase = null;
    heroSecret = null;
    heroMode = null;
    heroTell = null;
    heroLine = null;
    heroSeenBy = null;
    heroPortraitUrl = null;
    heroNemesisId = null;
    characterDesire = null;
  }

  /// Points the builder at a saved hero. Returns true when this is a different
  /// hero from the one already loaded, in which case the previous child's
  /// details are cleared first. Loading the same hero again keeps the draft.
  bool loadHero(Character character) {
    final switched = characterId != character.id;
    if (switched) resetChildSpecific();
    characterId = character.id;
    characterName = character.name;
    characterAge = character.age;
    characterGender = character.gender ?? 'Girl';
    selectedArchetypeId = character.role;
    generatedAvatar = character.generatedAvatar;
    if (character.pets != null) {
      final safePets = <Map<String, String>>[];
      for (final p in character.pets!) {
        try {
          safePets.add(Map<String, String>.from(p));
        } catch (_) {}
      }
      pets = safePets;
    }
    if (character.friends != null) {
      additionalCharacters = [...character.friends!];
    }
    if (character.personalitySliders != null) {
      personalitySliders = Map<String, int>.from(character.personalitySliders!);
    }
    return switched;
  }

  /// "What happens next": the server id and title of the story the next one
  /// carries on from. Set only by that button, for one story; deliberately
  /// not in [toJson], so a restored draft never continues a story by surprise.
  String? sequelOfStoryId;
  String? sequelOfTitle;

  /// Returns a deep copy of this WizardData.
  WizardData clone() {
    final c = WizardData();
    c.selectedArchetypeId = selectedArchetypeId;
    c.characterId = characterId;
    c.characterGender = characterGender;
    c.personalitySliders = Map<String, int>.from(personalitySliders);
    c.characterName = characterName;
    c.characterAge = characterAge;
    c.favoriteColor = favoriteColor;
    c.selectedHairStyle = selectedHairStyle;
    c.selectedSkinTone = selectedSkinTone;
    c.selectedOutfit = selectedOutfit;
    c.generatedAvatar = generatedAvatar;
    c.customAvatarPath = customAvatarPath;
    c.selectedCharacterAssetPath = selectedCharacterAssetPath;
    c.fears = List<String>.from(fears);
    c.strengths = List<String>.from(strengths);
    c.comfortItem = comfortItem;
    c.pets = pets.map((p) => Map<String, String>.from(p)).toList();
    c.petAvatars = Map.from(petAvatars);
    c.petPhotos = Map<String, String>.from(petPhotos);
    c.additionalCharacters = List<String>.from(additionalCharacters);
    c.coHeroProfiles = coHeroProfiles
        .map((k, v) => MapEntry(k, Map<String, dynamic>.from(v)));
    c.adultRelatives = adultRelatives.map((r) => Map<String, String>.from(r)).toList();
    c.selectedScenario = selectedScenario;
    c.selectedEmotionChips = List<String>.from(selectedEmotionChips);
    c.selectedFeeling = selectedFeeling;
    c.selectedTrigger = selectedTrigger;
    c.selectedBodySignal = selectedBodySignal;
    c.selectedCopingTool = selectedCopingTool;
    c.selectedRepairGoal = selectedRepairGoal;
    c.parentHiddenContext = parentHiddenContext;
    c.parentalNote = parentalNote;
    c.selectedCompanions = List<String>.from(selectedCompanions);
    c.companionNames = List<String>.from(companionNames);
    c.companionCustomNames = Map<String, String>.from(companionCustomNames);
    c.rhymeTimeMode = rhymeTimeMode;
    c.learningToReadMode = learningToReadMode;
    c.limerickMode = limerickMode;
    c.interactiveMode = interactiveMode;
    c.includeIllustrations = includeIllustrations;
    c.storyLength = storyLength;
    c.customElements = customElements;
    c.selectedGenre = selectedGenre;
    c.selectedSparkTool = selectedSparkTool;
    c.lifeChallenge = lifeChallenge;
    c.storyDnaContext = storyDnaContext;
    c.storyDnaOutcome = storyDnaOutcome;
    c.storyDnaAvoid = storyDnaAvoid;
    c.heroSuperpower = heroSuperpower;
    c.heroQuest = heroQuest;
    c.heroCostumeColor = heroCostumeColor;
    c.heroCapeStyle = heroCapeStyle;
    c.heroEmblem = heroEmblem;
    c.heroPower = heroPower;
    c.heroCatchphrase = heroCatchphrase;
    c.heroSecret = heroSecret;
    c.heroMode = heroMode;
    c.heroTell = heroTell;
    c.heroLine = heroLine;
    c.heroSeenBy = heroSeenBy;
    c.heroPortraitUrl = heroPortraitUrl;
    c.heroNemesisId = heroNemesisId;
    c.characterDesire = characterDesire;
    c.sequelOfStoryId = sequelOfStoryId;
    c.sequelOfTitle = sequelOfTitle;
    return c;
  }

  // Helper methods
  // A story is "step 1 complete" with a name plus an identity. The identity is
  // normally an archetype, but Superhero Mode supplies it via heroPower and
  // never sets selectedArchetypeId. Without this OR, a kid who jumps to the
  // Story-type page (via a progress-dot tap, bypassing the archetype page) and
  // launches Superhero Mode landed on Magic Review with the "Make my story"
  // button permanently greyed out and no explanation. wizard_data_mapper
  // already routes the superhero tier off heroPower (MT-118), so treating it as
  // a valid identity here keeps the two in step.
  bool get isStep1Complete =>
      (selectedArchetypeId != null ||
          (heroPower != null && heroPower!.trim().isNotEmpty)) &&
      characterName.isNotEmpty;

  bool get isStep2Complete => true; // Feeling section removed

  bool get isStep3Complete => true; // selectedCompanions is optional

  bool get isComplete => isStep1Complete && isStep3Complete;

  Map<String, dynamic> toJson() {
    return {
      'characterId': characterId,
      'gender': characterGender,
      'archetype': selectedArchetypeId,
      'personality': personalitySliders,
      'name': characterName,
      'age': characterAge,
      'favoriteColor': favoriteColor,
      'appearance': {
        'hair': selectedHairStyle,
        'skin': selectedSkinTone,
        'outfit': selectedOutfit,
      },
      if (generatedAvatar != null)
        'generated_avatar': generatedAvatar!.toJson(),
      if (customAvatarPath != null) 'customAvatarPath': customAvatarPath,
      if (selectedCharacterAssetPath != null)
        'selectedCharacterAssetPath': selectedCharacterAssetPath,
      'fears': fears,
      'strengths': strengths,
      'comfortItem': comfortItem,
      'pets': pets,
      'petAvatars':
          petAvatars.map((key, value) => MapEntry(key, value.toJson())),
      'additionalCharacters': additionalCharacters,
      'coHeroProfiles': coHeroProfiles,
      'adultRelatives': adultRelatives,
      'scenario': selectedScenario,
      'emotions': selectedEmotionChips,
      'selectedFeeling': selectedFeeling,
      'selectedTrigger': selectedTrigger,
      'selectedBodySignal': selectedBodySignal,
      'selectedCopingTool': selectedCopingTool,
      'selectedRepairGoal': selectedRepairGoal,
      'parentHiddenContext': parentHiddenContext,
      'parentalNote': parentalNote,
      'companions': selectedCompanions,
      'companionNames': companionNames,
      'companionCustomNames': companionCustomNames,
      'rhymeTimeMode': rhymeTimeMode,
      'learningToReadMode': learningToReadMode,
      'limerickMode': limerickMode,
      'interactiveMode': interactiveMode,
      'includeIllustrations': includeIllustrations,
      'storyLength': storyLength,
      'customElements': customElements,
      'selectedGenre': selectedGenre,
      'selectedSparkTool': selectedSparkTool,
      'lifeChallenge': lifeChallenge,
      'storyDnaContext': storyDnaContext,
      'storyDnaOutcome': storyDnaOutcome,
      'storyDnaAvoid': storyDnaAvoid,
      'heroSuperpower': heroSuperpower,
      'heroQuest': heroQuest,
      // Superhero Mode — snake_case keys to match backend payload.
      'hero_costume_color': heroCostumeColor,
      'hero_cape_style': heroCapeStyle,
      'hero_emblem': heroEmblem,
      'hero_power': heroPower,
      'hero_catchphrase': heroCatchphrase,
      'hero_secret': heroSecret,
      // Local-only (camelCase) — drives the teen flow on the client; not part of
      // the backend payload (that's built separately in wizard_data_mapper).
      'heroMode': heroMode,
      'hero_tell': heroTell,
      'hero_line': heroLine,
      'hero_seen_by': heroSeenBy,
      'hero_nemesis_id': heroNemesisId,
      'characterDesire': characterDesire,
    };
  }

  /// Restores a [WizardData] instance from a [toJson] snapshot.
  /// Unknown or missing keys are ignored — partial restores are safe.
  static WizardData fromJson(Map<String, dynamic> json) {
    final d = WizardData();
    d.characterId = json['characterId'] as String?;
    d.characterGender = (json['gender'] as String?) ?? 'Girl';
    d.selectedArchetypeId = json['archetype'] as String?;
    if (json['personality'] is Map) {
      d.personalitySliders = Map<String, int>.from(
        (json['personality'] as Map).map(
          (k, v) => MapEntry(k as String, (v as num).toInt()),
        ),
      );
    }
    d.characterName = (json['name'] as String?) ?? '';
    d.characterAge = (json['age'] as num?)?.toInt() ?? 8;
    d.favoriteColor = (json['favoriteColor'] as String?) ?? 'Gold';
    if (json['appearance'] is Map) {
      final a = json['appearance'] as Map;
      d.selectedHairStyle = (a['hair'] as String?) ?? '';
      d.selectedSkinTone = (a['skin'] as String?) ?? '';
      d.selectedOutfit = (a['outfit'] as String?) ?? '';
    }
    // The hero's and pets' pictures. [toJson] has always written these; they
    // were never read back, so a restored hero came back as a blank circle.
    try {
      if (json['generated_avatar'] is Map) {
        d.generatedAvatar = GeneratedAvatar.fromJson(
          Map<String, dynamic>.from(json['generated_avatar'] as Map),
        );
      }
      if (json['petAvatars'] is Map) {
        d.petAvatars = (json['petAvatars'] as Map).map(
          (k, v) => MapEntry(
            k as String,
            GeneratedAvatar.fromJson(Map<String, dynamic>.from(v as Map)),
          ),
        );
      }
    } catch (_) {
      // A picture that will not load is not worth losing the hero over.
    }
    d.customAvatarPath = json['customAvatarPath'] as String?;
    d.selectedCharacterAssetPath =
        json['selectedCharacterAssetPath'] as String?;
    d.fears = List<String>.from((json['fears'] as List?) ?? []);
    d.strengths = List<String>.from((json['strengths'] as List?) ?? []);
    d.comfortItem = json['comfortItem'] as String?;
    d.pets = ((json['pets'] as List?) ?? [])
        .map((p) => Map<String, String>.from(p as Map))
        .toList();
    d.additionalCharacters =
        List<String>.from((json['additionalCharacters'] as List?) ?? []);
    d.coHeroProfiles = ((json['coHeroProfiles'] as Map?) ?? const {}).map(
      (k, v) => MapEntry(k.toString(), Map<String, dynamic>.from(v as Map)),
    );
    d.adultRelatives = ((json['adultRelatives'] as List?) ?? [])
        .map((r) => Map<String, String>.from(r as Map))
        .toList();
    d.selectedScenario = json['scenario'] as String?;
    d.selectedEmotionChips =
        List<String>.from((json['emotions'] as List?) ?? []);
    d.selectedFeeling = json['selectedFeeling'] as String?;
    d.selectedTrigger = json['selectedTrigger'] as String?;
    d.selectedBodySignal = json['selectedBodySignal'] as String?;
    d.selectedCopingTool = json['selectedCopingTool'] as String?;
    d.selectedRepairGoal = json['selectedRepairGoal'] as String?;
    d.parentHiddenContext = json['parentHiddenContext'] as String?;
    d.parentalNote = json['parentalNote'] as String?;
    d.selectedCompanions =
        List<String>.from((json['companions'] as List?) ?? []);
    d.companionNames =
        List<String>.from((json['companionNames'] as List?) ?? []);
    if (json['companionCustomNames'] is Map) {
      d.companionCustomNames = Map<String, String>.from(
          json['companionCustomNames'] as Map);
    }
    d.rhymeTimeMode = (json['rhymeTimeMode'] as bool?) ?? false;
    d.learningToReadMode = (json['learningToReadMode'] as bool?) ?? false;
    d.limerickMode = (json['limerickMode'] as bool?) ?? false;
    d.interactiveMode = (json['interactiveMode'] as bool?) ?? false;
    d.includeIllustrations = (json['includeIllustrations'] as bool?) ?? true;
    d.storyLength = (json['storyLength'] as String?) ?? 'standard';
    d.customElements = (json['customElements'] as String?) ?? '';
    d.selectedGenre = json['selectedGenre'] as String?;
    d.selectedSparkTool = json['selectedSparkTool'] as String?;
    d.lifeChallenge = json['lifeChallenge'] as String?;
    d.storyDnaContext = json['storyDnaContext'] as String?;
    d.storyDnaOutcome = json['storyDnaOutcome'] as String?;
    d.storyDnaAvoid = json['storyDnaAvoid'] as String?;
    d.heroSuperpower = json['heroSuperpower'] as String?;
    d.heroQuest = json['heroQuest'] as String?;
    // Superhero Mode — accept both snake_case (preferred, backend-aligned) and
    // legacy camelCase, in case an older snapshot exists.
    d.heroCostumeColor =
        (json['hero_costume_color'] ?? json['heroCostumeColor']) as String?;
    d.heroCapeStyle =
        (json['hero_cape_style'] ?? json['heroCapeStyle']) as String?;
    d.heroEmblem = (json['hero_emblem'] ?? json['heroEmblem']) as String?;
    d.heroPower = (json['hero_power'] ?? json['heroPower']) as String?;
    d.heroCatchphrase =
        (json['hero_catchphrase'] ?? json['heroCatchphrase']) as String?;
    d.heroSecret = (json['hero_secret'] ?? json['heroSecret']) as String?;
    d.heroMode = json['heroMode'] as String?;
    d.heroTell = (json['hero_tell'] ?? json['heroTell']) as String?;
    d.heroLine = (json['hero_line'] ?? json['heroLine']) as String?;
    d.heroSeenBy = (json['hero_seen_by'] ?? json['heroSeenBy']) as String?;
    d.heroNemesisId =
        (json['hero_nemesis_id'] ?? json['heroNemesisId']) as String?;
    d.characterDesire = json['characterDesire'] as String?;
    return d;
  }
}
