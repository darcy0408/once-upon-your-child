/// Riddles and jokes shown on the story waiting screen for the Explorer
/// (6-8) band. Hand-written and owner-reviewed: nothing here is generated at
/// runtime, so the list is the whole of what a child can be shown.
///
/// Keep every entry readable by a six-year-old, free of brand names, and
/// free of anything scary, gross or unkind.
class WaitingRiddle {
  final String question;
  final String answer;

  const WaitingRiddle(this.question, this.answer);
}

const List<WaitingRiddle> explorerWaitingRiddles = <WaitingRiddle>[
  WaitingRiddle('What has hands but can\'t clap?', 'A clock!'),
  WaitingRiddle('What has to be broken before you can use it?', 'An egg!'),
  WaitingRiddle('What gets wetter the more it dries?', 'A towel!'),
  WaitingRiddle('What has a neck but no head?', 'A bottle!'),
  WaitingRiddle('What goes up but never comes down?', 'Your age!'),
  WaitingRiddle('What has legs but can\'t walk?', 'A table!'),
  WaitingRiddle('What is full of holes but still holds water?', 'A sponge!'),
  WaitingRiddle('What has teeth but can\'t bite?', 'A comb!'),
  WaitingRiddle('What has one eye but can\'t see?', 'A needle!'),
  WaitingRiddle(
      'What has a thumb and four fingers but isn\'t alive?', 'A glove!'),
  WaitingRiddle('What runs but never walks?', 'A river!'),
  WaitingRiddle('What has keys but can\'t open a door?', 'A piano!'),
  WaitingRiddle('What comes down but never goes up?', 'Rain!'),
  WaitingRiddle('Which building has the most stories?', 'The library!'),
  WaitingRiddle('What has words but never speaks?', 'A book!'),
  WaitingRiddle('What kind of room has no doors or windows?', 'A mushroom!'),
  WaitingRiddle('What falls in winter but never gets hurt?', 'Snow!'),
  WaitingRiddle('What do you call a sleeping dinosaur?', 'A dino-snore!'),
  WaitingRiddle(
      'Why did the teddy bear say no to dessert?', 'It was already stuffed!'),
  WaitingRiddle('What do you call a bear with no teeth?', 'A gummy bear!'),
  WaitingRiddle('Why did the cookie go to the doctor?', 'It felt crummy!'),
  WaitingRiddle('What is a cat\'s favorite color?', 'Purr-ple!'),
  WaitingRiddle('What do elves learn at school?', 'The elf-abet!'),
  WaitingRiddle('What time is it when an elephant sits on your fence?',
      'Time to get a new fence!'),
  WaitingRiddle('Why are fish so smart?', 'They live in schools!'),
  WaitingRiddle(
      'What do you call a dog that does magic?', 'A labra-cadabra-dor!'),
  WaitingRiddle('How do you make an octopus laugh?', 'With ten-tickles!'),
  WaitingRiddle('What did one wall say to the other wall?',
      'I\'ll meet you at the corner!'),
  WaitingRiddle(
      'Why did the banana go to the doctor?', 'It wasn\'t peeling well!'),
  WaitingRiddle('Where do cows go for fun?', 'To the moo-vies!'),
];
