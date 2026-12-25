/**
 * The puzzles of Links. Each has four lines, from the easiest group (yellow) to the hardest
 * (purple): the group's name, then its four words. "___" in a name is where the word goes.
 *
 * Words that seem to fit two groups are on purpose, but only one way of making four groups may
 * work. A chat goes through the puzzles in this order, starting somewhere in the list, so add new
 * ones at the end. Changing how many there are makes chats jump to another place in it.
 */
const TEXT = `
Shades of blue: Navy, Teal, Cobalt, Azure
Baking needs: Flour, Sugar, Yeast, Butter
Card games: Hearts, Spades, Rummy, War
___ fly: Fire, Dragon, House, Horse

Planets: Mars, Venus, Saturn, Neptune
Candy bars: Snickers, Twix, Milky Way, KitKat
Ways to laugh: Giggle, Chuckle, Cackle, Chortle
___ ring: Ear, Key, Nose, Onion

Breakfast foods: Waffle, Bacon, Omelet, Cereal
Dances: Tango, Salsa, Waltz, Swing
On a playground: Monkey bars, Seesaw, Sandbox, Jungle gym
Can't decide: Waver, Dither, Hesitate, Hedge

Pets: Dog, Cat, Hamster, Goldfish
Tools: Hammer, Saw, Drill, Pliers
They have a key: Piano, Map, Lock, Diary
Sharks: Tiger, Great white, Nurse, Bull

Farm animals: Cow, Goat, Sheep, Horse
US states: Utah, Maine, Ohio, Texas
Pasta: Penne, Ziti, Orzo, Linguine
They hide a body part: Farmer, Shipment, Clipboard, Beard

It falls from the sky: Rain, Snow, Hail, Sleet
Greetings: Hello, Howdy, Hi, Aloha
Royalty: King, Queen, Duke, Prince
___ cake: Cup, Pan, Cheese, Short

Fruits: Apple, Banana, Mango, Grape
Places to live: Igloo, Cabin, Cottage, Tepee
Tech companies: Google, Netflix, Intel, Adobe
Rivers: Nile, Danube, Amazon, Thames

Sea animals: Whale, Dolphin, Octopus, Crab
Always complaining: Grouch, Crank, Sourpuss, Grump
NFL players: Bear, Falcon, Raven, Bronco
___ bird: Blue, Black, Song, Jail

Vegetables: Carrot, Celery, Spinach, Broccoli
What you owe: Tab, Bill, Invoice, Balance
Poker moves: Fold, Raise, Call, Check
They sound like letters: Bee, Sea, Tea, Why

Seasons: Spring, Summer, Winter, Fall
Lose your balance: Stumble, Tumble, Topple, Slip
Where water comes from: Well, Fountain, Creek, Brook
___ time: Bed, Day, Life, Half

Kitchen tools: Whisk, Ladle, Spatula, Grater
At the beach: Sand, Towel, Umbrella, Shells
Kinds of music: Rock, Jazz, Blues, Country
___ paper: News, Wall, Toilet, Wax

Numbers in Spanish: Uno, Dos, Tres, Cinco
Card games: Poker, Bridge, Solitaire, Go Fish
Parts of a guitar: Neck, Strings, Frets, Body
They have teeth: Comb, Saw, Zipper, Gear

School subjects: Math, History, Science, Art
The Simpsons: Homer, Marge, Bart, Lisa
Baseball: Pitcher, Umpire, Inning, Bunt
They have an eye: Needle, Potato, Hurricane, Cyclops

Zoo animals: Lion, Zebra, Giraffe, Elephant
Cold: Icy, Chilly, Frosty, Frigid
Disney movies: Frozen, Moana, Bambi, Tangled
___ fish: Cat, Sword, Star, Gold

Coins: Penny, Nickel, Dime, Quarter
Metals: Copper, Iron, Zinc, Tin
Football: Tackle, Punt, Blitz, Huddle
___ man, the hero: Spider, Bat, Ant, Super

Trees: Oak, Maple, Pine, Birch
Parts of a hand: Palm, Thumb, Knuckle, Finger
Want badly: Crave, Yearn, Ache, Hunger
___ board: Skate, Surf, Key, Card

Colors: Red, Green, Purple, Brown
Citrus fruits: Lemon, Orange, Grapefruit, Yuzu
Golf: Tee, Putt, Caddie, Bogey
They sound like body parts: Knows, Heal, Tow, Hare

Start of the day: Dawn, Sunrise, Daybreak, Sunup
Feelings: Anger, Fear, Disgust, Envy
At sea: Wave, Current, Reef, Buoy
Laundry detergents: Tide, Gain, Cheer, Persil

Pizza toppings: Pepperoni, Mushroom, Olive, Sausage
Amphibians: Frog, Newt, Salamander, Axolotl
Super Mario: Mario, Luigi, Toad, Peach
Shades of green: Forest, Mint, Sage, Emerald

Shapes: Circle, Square, Triangle, Oval
In a theater: Stage, Curtain, Balcony, Aisle
Percussion: Drum, Cymbal, Gong, Maracas
___ office: Post, Box, Home, Front

Dog breeds: Poodle, Beagle, Boxer, Pug
Athletes: Golfer, Swimmer, Goalie, Sprinter
Peter Pan: Wendy, Tinker Bell, Smee, Lost Boys
Punches: Jab, Hook, Uppercut, Cross

Breads: Rye, Sourdough, Pita, Naan
Money: Dough, Cash, Bucks, Loot
Deer: Fawn, Doe, Stag, Antler
They sound like do-re-mi: Ray, Far, Sew, Tea

Candy: Gum, Lollipop, Taffy, Licorice
In your mouth: Tongue, Teeth, Tonsils, Braces
They hold pants up or shut: Belt, Suspenders, Zipper, Button
___ stick: Lip, Chop, Drum, Slap

Insects: Ant, Bee, Moth, Wasp
The Wizard of Oz: Dorothy, Toto, Tin Man, Scarecrow
Volkswagens: Golf, Jetta, Passat, Beetle
The same four letters: Pots, Tops, Spot, Opts

Cheeses: Cheddar, Swiss, Brie, Gouda
Pastries: Croissant, Eclair, Strudel, Danish
From a European country: Finnish, Irish, Greek, Dutch
Make shiny: Buff, Wax, Rub, Polish

School supplies: Pencil, Ruler, Eraser, Glue
Leaders: President, Emperor, Chief, Captain
Mattress sizes: Twin, Full, King, Crib
___ storm: Brain, Snow, Thunder, Sand

Hats: Beret, Fedora, Beanie, Sombrero
Sewing: Needle, Thread, Fabric, Bobbin
Monopoly pieces: Thimble, Top hat, Battleship, Wheelbarrow
___ cap: Knee, Night, Bottle, Ice

Fast: Quick, Rapid, Speedy, Swift
Singers: Adele, Rihanna, Beyonce, Shakira
Gymnastics: Vault, Rings, Beam, Floor
___ light: Flash, Day, Moon, Spot

Board games: Monopoly, Clue, Sorry, Risk
Bit of help: Tip, Pointer, Suggestion, Hint
Danger: Hazard, Peril, Threat, Menace
They hide a number: Bone, Often, Weight, Canine

Fish: Trout, Salmon, Tuna, Cod
Instruments: Flute, Cello, Harp, Trumpet
Complain: Whine, Grumble, Gripe, Moan
Another word backward: Stressed, Parts, Loop, Diaper

Drinks: Coffee, Soda, Juice, Milk
For a baby: Crib, Rattle, Bottle, Bib
Ways to swim: Butterfly, Crawl, Backstroke, Doggy paddle
___ table: Dining, Pool, Card, Periodic

Vehicles: Truck, Van, Bus, Taxi
Harry Potter: Harry, Ron, Hagrid, Dobby
Shoes: Sneaker, Loafer, Clog, Sandal
Block: Jam, Plug, Dam, Obstruct

Birds: Robin, Eagle, Owl, Parrot
Batman: Joker, Alfred, Batmobile, Catwoman
Golf scores: Par, Bogey, Birdie, Ace
Imitate: Echo, Mimic, Copy, Ape

Parts of the body: Arm, Leg, Knee, Elbow
Pasta: Macaroni, Spaghetti, Lasagna, Ravioli
Pirates: Eye patch, Hook, Treasure, Plank
___ chair: Wheel, Rocking, High, Beach

Nuts: Almond, Cashew, Pecan, Walnut
Pies: Apple, Cherry, Pumpkin, Key lime
Peanuts characters: Snoopy, Linus, Lucy, Woodstock
___ bow: Rain, El, Cross, Long

In space: Comet, Asteroid, Moon, Star
Valentine's Day: Roses, Chocolate, Heart, Card
Santa's reindeer: Dasher, Dancer, Vixen, Cupid
Cleaning brands: Ajax, Windex, Lysol, Clorox

Winter clothes: Scarf, Mittens, Parka, Boots
Wild dogs: Fox, Coyote, Jackal, Dingo
Eat fast: Gobble, Devour, Wolf, Inhale
___ hole: Pot, Key, Man, Rabbit

Dairy: Milk, Yogurt, Cream, Butter
Baby animals: Calf, Cub, Foal, Kitten
Tease: Rib, Kid, Josh, Needle
Ice ___: Cube, Berg, Skate, Age

Jobs: Teacher, Nurse, Chef, Plumber
Boats: Canoe, Ferry, Yacht, Raft
Hondas: Accord, Pilot, Odyssey, Fit
The same backward: Level, Radar, Civic, Kayak

Flowers: Rose, Tulip, Daisy, Lily
Went up: Climbed, Soared, Ascended, Mounted
Disney ducks: Donald, Huey, Dewey, Louie
___ pad: Note, Mouse, Launch, Knee

In an office: Stapler, Printer, Desk, Copier
Fasteners: Nail, Screw, Rivet, Bolt
Run away: Flee, Scram, Skedaddle, Vamoose
Computer keys: Shift, Tab, Enter, Escape

Chess pieces: Rook, Bishop, Knight, Pawn
Shrek: Donkey, Fiona, Dragon, Farquaad
Cheat: Swindle, Con, Scam, Fleece
Silent first letter: Gnome, Wrist, Psalm, Knot

Halloween: Costume, Pumpkin, Candy, Ghost
Cinderella: Slipper, Stepsister, Ball, Midnight
Pay no attention to: Snub, Shun, Avoid, Ignore
___ corn: Pop, Uni, Pepper, Sweet

Sandwiches: BLT, Club, Reuben, Panini
Doing laundry: Washer, Dryer, Hamper, Lint
On social media: Like, Share, Comment, Follow
In a golf bag: Driver, Putter, Wedge, Iron

In a church: Priest, Altar, Choir, Pew
Physics: Force, Mass, Energy, Motion
Space movies: Alien, Gravity, Interstellar, Apollo 13
___ field: Corn, Battle, Mine, Air

Hairstyles: Braid, Bun, Ponytail, Mohawk
On a hamburger: Patty, Ketchup, Pickle, Lettuce
Tricky spot: Jam, Bind, Fix, Pinch
___ cut: Paper, Crew, Short, Under

Months: March, April, May, August
Walk: Stroll, Stride, Strut, Tread
Helping verbs: Could, Might, Should, Would
Impressive: Grand, Majestic, Noble, Regal

Computer parts: Mouse, Monitor, Keyboard, Speaker
Rodents: Rat, Squirrel, Beaver, Gerbil
Lizards: Iguana, Gecko, Chameleon, Skink
Keep an eye on: Watch, Observe, Track, Oversee

To eat with: Fork, Spoon, Knife, Chopsticks
Roads: Street, Avenue, Lane, Boulevard
Bowling: Pin, Strike, Spare, Gutter
Extra: Surplus, Backup, Leftover, Bonus

Snakes: Python, Rattler, Viper, Boa
Yoga poses: Cobra, Tree, Warrior, Plank
NBA players: Laker, Bull, Rocket, Net
Programming languages: Java, Ruby, Swift, Basic

Toys: Lego, Slinky, Yo-yo, Barbie
Toy Story: Woody, Buzz, Rex, Jessie
Bees: Hive, Honey, Sting, Nectar
Haircuts: Bob, Pixie, Mullet, Fade

Fairy tale beings: Elf, Giant, Troll, Ogre
Huge: Massive, Enormous, Vast, Colossal
Trouble online: Spam, Pop-up, Virus, Phishing
Baseball players: Cub, Red, Met, Yankee

To read: Novel, Textbook, Newspaper, Comic
New: Fresh, Original, Recent, Modern
Funny person: Clown, Joker, Jester, Wit
Magazines: Time, People, Vogue, Fortune

Ways to cook: Boil, Fry, Roast, Bake
Make fun of: Mock, Tease, Taunt, Ridicule
French ___: Bulldog, Kiss, Horn, Press
___ proof: Water, Fire, Bullet, Child

Camping: Tent, Lantern, Campfire, Backpack
Wild weather: Tornado, Blizzard, Hurricane, Flood
Marvel heroes: Hulk, Thor, Wolverine, Storm
Lose your temper: Tantrum, Fit, Outburst, Meltdown

At the dentist: Floss, Crown, Filling, Cavity
Royal things: Throne, Scepter, Palace, Castle
Dance moves: Twist, Macarena, Moonwalk, Worm
Book___: Shelf, Mark, Case, Store

Clothes: Shirt, Pants, Dress, Socks
Breathe hard: Gasp, Wheeze, Puff, Huff
Hit: Slap, Smack, Whack, Swat
They hide an animal: Goatee, Education, Scowl, Bathtub

Arithmetic: Add, Subtract, Multiply, Divide
Making a movie: Actor, Scene, Director, Script
Split: Separate, Part, Sever, Cleave
They sound like numbers: Won, Too, For, Ate

Ice cream: Cone, Scoop, Sundae, Sprinkles
Signs of the zodiac: Leo, Aries, Gemini, Libra
On the road: Stop sign, Signal, Lane, Detour
In the news: Story, Headline, Report, Article

They fly: Kite, Helicopter, Drone, Jet
A clown has them: Red nose, Wig, Big shoes, Makeup
Talk on and on: Ramble, Babble, Blather, Yammer
Get bigger: Swell, Expand, Inflate, Balloon

Getting around town: Subway, Tram, Bike, Bus
Fast food: Sonic, KFC, Taco Bell, Popeyes
Peppers: Jalapeno, Chipotle, Habanero, Cayenne
___ stop: Pit, Short, Door, Whistle

Winnie the Pooh: Pooh, Tigger, Eeyore, Piglet
Baby animals: Lamb, Chick, Duckling, Calf
Parts of a leg: Thigh, Shin, Ankle, Knee
Night___: Owl, Gown, Mare, Fall

In a bathroom: Sink, Toilet, Shower, Mirror
Go underwater: Submerge, Dive, Plunge, Snorkel
Basketball: Dribble, Rebound, Layup, Dunk
___ party: Slumber, Tea, Birthday, Search

Space travel: Capsule, Astronaut, Launchpad, Satellite
Salad greens: Kale, Romaine, Iceberg, Rocket
Chewing gum: Trident, Orbit, Eclipse, Bubblicious
More: Extra, Further, Additional, Another

Thanksgiving dinner: Turkey, Stuffing, Gravy, Cranberry
Cooking fats: Lard, Oil, Butter, Margarine
Countries: Chile, Greece, Hungary, Chad
In a pillow: Feathers, Foam, Down, Cotton

Music: Note, Chord, Melody, Rhythm
Written messages: Letter, Memo, Email, Postcard
Become aware of: Notice, See, Detect, Perceive
Dog names: Rover, Fido, Spot, Buddy

Hot drinks: Cocoa, Cider, Latte, Espresso
Muppets: Elmo, Kermit, Miss Piggy, Fozzie
Not afraid: Bold, Fearless, Daring, Heroic
Pixar movies: Coco, Up, Cars, Brave

Big cats: Lion, Leopard, Jaguar, Cheetah
Pet cats: Siamese, Persian, Tabby, Calico
Cars: Lexus, Ford, Honda, Dodge
Avoid: Duck, Evade, Sidestep, Skirt

Water birds: Duck, Goose, Swan, Pelican
King Arthur: Lancelot, Guinevere, Merlin, Excalibur
Top Gun: Maverick, Iceman, Viper, Hollywood
___ tape: Masking, Video, Scotch, Measuring

Parts of a day: Second, Minute, Hour, Morning
Tiny: Small, Wee, Teeny, Little
Place in a race: First, Third, Fourth, Last
Go on: Continue, Persist, Endure, Remain

Fabrics: Cotton, Silk, Denim, Velvet
Jewelry: Necklace, Bracelet, Earring, Brooch
Boxing: Ring, Gloves, Bell, Round
___ worm: Earth, Glow, Inch, Book

Garden tools: Rake, Shovel, Hoe, Hose
Snacks: Popcorn, Pretzels, Trail mix, Crackers
In a casino: Dice, Chips, Dealer, Roulette
Firefighters: Ladder, Helmet, Axe, Hydrant

Fonts: Arial, Courier, Times, Calibri
They bring things: Messenger, Carrier, Mailman, Waiter
Track and field: Hurdles, Relay, Javelin, Shot put
New York teams: Yankees, Knicks, Jets, Rangers

Directions: North, East, South, West
For math class: Compass, Protractor, Ruler, Calculator
On a hike: Boots, Trail, Map, Canteen
They have needles: Cactus, Syringe, Pine tree, Porcupine

Soups: Chowder, Minestrone, Bisque, Gumbo
Gemstones: Emerald, Sapphire, Opal, Topaz
Red things: Tomato, Fire truck, Stop sign, Ruby
___ engine: Search, Steam, Jet, Diesel

Cereals: Cheerios, Trix, Kix, Chex
Magicians have them: Wand, Cape, Rabbit, Top hat
Kinds of land: Island, Peninsula, Isthmus, Plateau
Airlines: United, Southwest, Delta, Frontier

At school: Principal, Classroom, Recess, Homework
In a courtroom: Judge, Jury, Lawyer, Witness
Stop for a bit: Pause, Rest, Breather, Timeout
Tennis: Ace, Serve, Volley, Deuce

At a picnic: Basket, Blanket, Sandwich, Ants
Thin covering: Coat, Layer, Sheet, Film
Cameras: Lens, Flash, Tripod, Shutter
Parts of a window: Pane, Sill, Frame, Screen

Sports: Soccer, Tennis, Hockey, Cricket
Tiny pests: Fly, Flea, Mosquito, Gnat
Pinocchio: Geppetto, Puppet, Whale, Long nose
___ market: Super, Stock, Farmers, Black

Bears: Polar, Grizzly, Panda, Teddy
Ivy League: Yale, Harvard, Brown, Princeton
Presidents: Lincoln, Grant, Ford, Taft
Give: Award, Donate, Bestow, Present

Australia: Kangaroo, Koala, Didgeridoo, Boomerang
Friends characters: Ross, Rachel, Monica, Joey
Go back: Return, Revert, Retreat, Reverse
Subarus: Forester, Outback, Ascent, Legacy

Desserts: Brownie, Pudding, Cheesecake, Pie
Greek letters: Alpha, Beta, Gamma, Omega
Tests: Exam, Quiz, Trial, Audition
Cow___: Boy, Girl, Bell, Hide

Ways to make eggs: Scrambled, Poached, Fried, Boiled
Mixed up: Jumbled, Muddled, Shuffled, Tangled
Stole: Swiped, Nabbed, Pinched, Lifted
They sound like animals: Bare, Dear, Hoarse, Wail

In a wallet: Cash, License, Photos, Credit card
At the end of a show: Clap, Cheer, Encore, Curtain
A referee has them: Stripes, Coin, Yellow card, Whistle
Famous Johnnys: Depp, Carson, Appleseed, Bravo

Cartoon cats: Garfield, Tom, Sylvester, Felix
Presidents: Carter, Truman, Nixon, Obama
Male animals: Rooster, Stallion, Ram, Bull
Run into: Slam, Crash, Bump, Collide

Elements: Oxygen, Helium, Carbon, Neon
Bright: Vivid, Glowing, Radiant, Dazzling
Superman: Clark, Cape, Lois, Krypton
Explorers: Columbus, Magellan, Cook, Lewis

Furniture: Sofa, Chair, Bed, Dresser
Parts of a pencil: Tip, Wood, Eraser, Lead
Be in charge: Run, Host, Head, Direct
Parts of a river: Mouth, Bank, Fork, Delta

On toast: Jam, Butter, Honey, Avocado
Sweet names: Darling, Sweetie, Cutie, Dear
In guacamole: Onion, Cilantro, Lime, Salt
___ nut: Dough, Coco, Wal, Chest

In the sky: Cloud, Sun, Rainbow, Stars
Round things: Marble, Pearl, Orange, Bubble
Newspapers: Post, Herald, Tribune, Globe
Parts of a fence: Gate, Picket, Rail, Slat

Playground games: Tag, Hopscotch, Kickball, Four square
In a clothing store: Hanger, Label, Size, Price
Airplanes: Cockpit, Wing, Tail, Runway
Go after: Shadow, Trail, Stalk, Chase

Cowboys have them: Lasso, Saddle, Spurs, Stetson
The Jetsons: George, Jane, Judy, Elroy
Texas teams: Texans, Astros, Mavericks, Rangers
Weigh down: Burden, Load, Tax, Encumber

Sandwich fillings: Tuna, Ham, Turkey, Egg salad
In the Bible: Noah, Moses, David, Adam
Alvin and the Chipmunks: Alvin, Simon, Dave, Theodore
Presidents' first names: Abraham, George, Franklin, Ulysses

Winter sports: Skiing, Luge, Curling, Bobsled
On a Christmas tree: Ornament, Tinsel, Lights, Star
At the hair salon: Perm, Highlights, Trim, Dye
Big win: Rout, Landslide, Sweep, Blowout

To clean with: Mop, Broom, Sponge, Bucket
SpongeBob: Patrick, Squidward, Plankton, Mr. Krabs
Grease characters: Danny, Rizzo, Kenickie, Sandy
___ list: Grocery, Guest, Play, Wish

Apes and monkeys: Gorilla, Chimp, Baboon, Orangutan
Groups of animals: Pack, Herd, Flock, Swarm
Fill up: Load, Stuff, Cram, Jam
Deadly sins: Greed, Envy, Sloth, Pride

Meals: Breakfast, Lunch, Dinner, Supper
Hotels: Hilton, Marriott, Hyatt, Sheraton
Hard to see through: Mist, Haze, Cloud, Fog
Two words in one: Smog, Brunch, Spork, Sitcom

At the doctor's: Ointment, Stitches, Bandage, Crutch
Making movies: Crew, Extras, Director, Cast
Fishing: Rod, Reel, Bait, Lure
Attract: Tempt, Entice, Draw, Charm

Top: Peak, Summit, Apex, Pinnacle
Toothpastes: Crest, Sensodyne, Aquafresh, Close-up
Grains: Barley, Oats, Quinoa, Wheat
Universities: Duke, Rice, Stanford, Purdue

Sodas: Coke, Sprite, Fanta, Pepsi
Question words: What, When, Where, How
Magical little ones: Pixie, Nymph, Gnome, Leprechaun
Doctor ___: Seuss, Dolittle, Who, Strange

Parts of a car: Trunk, Hood, Bumper, Tire
For a trip: Suitcase, Duffel, Carry-on, Tote
Wear out: Drain, Fatigue, Weary, Sap
Parts of a jacket: Sleeve, Pocket, Collar, Cuff

Bodies of water: Lake, Ocean, Bay, Pond
Spices: Cinnamon, Paprika, Cumin, Nutmeg
Horse colors: Chestnut, Palomino, Roan, Buckskin
___ bean: Kidney, Lima, Navy, Pinto

Languages: French, Spanish, Latin, Greek
Capitals in South America: Lima, Quito, Bogota, Santiago
Roman gods: Mercury, Jupiter, Cupid, Neptune
Star Trek: Spock, Klingon, Enterprise, Vulcan

Vegetables: Potato, Corn, Peas, Beet
Foot troubles: Blister, Bunion, Callus, Sprain
Rhythm: Tempo, Pulse, Beat, Cadence
Parking ___: Lot, Garage, Ticket, Meter

On a farm: Barn, Silo, Tractor, Coop
Steady: Firm, Secure, Solid, Stable
Businesses: Company, Agency, Corporation, Startup
___ owl: Snowy, Horned, Screech, Burrowing

Places to eat: Cafe, Diner, Bistro, Deli
At the gym: Treadmill, Weights, Bench, Locker
Seats: Stool, Couch, Throne, Recliner
___ bell: Dumb, Door, Cow, Blue

Christmas: Tree, Sleigh, Stocking, Mistletoe
Angry: Furious, Livid, Irate, Fuming
The Grinch: Whoville, Max, Cindy Lou, Roast beast
Santa ___: Fe, Monica, Barbara, Cruz

They open: Door, Jar, Umbrella, Gift
Shake: Jolt, Jostle, Rattle, Tremble
Show: Display, Exhibit, Unveil, Reveal
Rock bands: Queen, Journey, Kiss, Rush

Mexican food: Taco, Burrito, Enchilada, Nachos
Pasta sauces: Pesto, Marinara, Alfredo, Ragu
Shades of white: Cream, Pearl, Eggshell, Snow
Soaps: Dove, Dial, Ivory, Zest

Exercises: Squat, Lunge, Push-up, Crunch
Old phones: Dial, Cord, Handset, Booth
Football players: Center, Safety, Kicker, Receiver
Captain ___: Hook, America, Kirk, Planet

They have wheels: Skateboard, Wagon, Scooter, Bicycle
Dogs do it: Bark, Fetch, Beg, Wag
Parts of a tree: Root, Branch, Twig, Trunk
Nissans: Leaf, Altima, Rogue, Maxima

At the circus: Clown, Acrobat, Trapeze, Juggler
Finding Nemo: Nemo, Dory, Marlin, Crush
Be fond of: Adore, Love, Admire, Cherish
High-class: Posh, Swanky, Fancy, Ritzy

Scary: Spooky, Creepy, Eerie, Frightening
Great Lakes: Erie, Huron, Ontario, Superior
Taking it easy: Resting, Lounging, Chilling, Loafing
Spice Girls: Posh, Ginger, Sporty, Baby

Bones: Skull, Spine, Rib, Pelvis
Parts of a book: Cover, Page, Title, Chapter
At a barbecue: Brisket, Pulled pork, Coleslaw, Cornbread
Keep out of sight: Hide, Conceal, Mask, Veil

Dinosaurs: T. rex, Stegosaurus, Raptor, Triceratops
Fried chicken: Wing, Drumstick, Strip, Nugget
Basketball players: Hawk, Celtic, Knick, Pacer
Kind: Tender, Caring, Warm, Gentle

At the airport: Gate, Pilot, Luggage, Security
TV shows: Episode, Season, Finale, Sitcom
Add taste: Spice, Marinate, Salt, Flavor
They rhyme with late: Eight, Straight, Weight, Skate
`;

export interface LinksGroup {
  name: string;
  words: string[];
}

/** Four groups each, easiest first. */
export const PUZZLES: LinksGroup[][] = TEXT.trim().split("\n\n").map((puzzle) => (
  puzzle.split("\n").map((line) => {
    const [name, words] = line.split(": ");
    return {name, words: words.split(", ")};
  })
));
