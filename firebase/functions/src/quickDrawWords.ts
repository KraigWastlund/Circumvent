/**
 * What people draw in Quick Draw. A game takes its words from one pack; `default` is the only one
 * so far. A themed pack (holidays, animals, food, movies) is another entry here, plus a way to
 * choose it when starting a game. Everything must be fit for a family chat and possible to draw
 * in 45 seconds. Lowercase, with a space between the words of a longer one, never twice in a pack.
 */
export interface WordPack {
  name: string;
  words: readonly string[];
}

const list = (words: string): string[] => words.split(",").map((word) => word.trim().replace(/\s+/g, " "));

export const WORD_PACKS = {
  default: {
    name: "Everyday",
    words: list(`
      cat, dog, fish, bird, horse, cow, pig, sheep, duck, chicken, rabbit, mouse, elephant, giraffe, lion, tiger, bear,
      monkey, snake, turtle, frog, whale, shark, dolphin, octopus, crab, penguin, owl, butterfly, spider, snail, bee,
      ladybug, dinosaur, dragon, unicorn, camel, kangaroo, zebra, hedgehog, starfish, jellyfish, flamingo, yak,
      apple, banana, cherry, grapes, strawberry, pineapple, watermelon, lemon, carrot, corn, mushroom, pumpkin, tomato,
      pizza, hamburger, hot dog, sandwich, taco, ice cream, cupcake, birthday cake, cookie, donut, popcorn, pancakes,
      egg, cheese, bread, lollipop, french fries, spaghetti, pretzel, milkshake, tea cup,
      sun, moon, star, cloud, rainbow, rain, snowflake, lightning, tornado, mountain, volcano, river, beach, island,
      desert, waterfall, tree, flower, cactus, leaf, palm tree, campfire, planet, snowman, sunflower,
      house, castle, tent, igloo, barn, lighthouse, bridge, windmill, skyscraper, church, school, pyramid, tree house,
      car, bus, truck, train, airplane, helicopter, boat, sailboat, submarine, rocket, bicycle, motorcycle, tractor,
      fire truck, hot air balloon, skateboard, sled, canoe, traffic light, stop sign,
      chair, table, bed, lamp, door, window, clock, key, book, pencil, scissors, umbrella, glasses, backpack, suitcase,
      telephone, computer, television, camera, light bulb, candle, mirror, toothbrush, bathtub, toilet, broom, bucket,
      ladder, hammer, saw, paintbrush, envelope, balloon, present, teddy bear, robot, puzzle, dice, kite, crayon,
      spoon, fork, frying pan, teapot, bottle, vacuum cleaner, washing machine, alarm clock, magnet, telescope, anchor,
      hat, crown, shoe, sock, boot, mitten, scarf, shirt, pants, dress, tie, ring, necklace, watch, belt, swimsuit,
      eye, ear, nose, hand, foot, tooth, tongue, mustache, beard, skeleton, heart, bone,
      baby, pirate, princess, king, wizard, witch, mermaid, ghost, clown, astronaut, cowboy, firefighter, chef, doctor,
      ballerina, superhero, ninja, angel, scarecrow, alien,
      guitar, piano, drum, trumpet, violin, microphone, headphones,
      soccer ball, basketball, baseball bat, football, tennis racket, bowling, fishing, swimming, ice skating, skiing,
      surfing, golf, trophy, medal, trampoline, swing, slide, roller coaster, ferris wheel, seesaw, sandcastle,
      treasure chest, map, flag, spider web, bird nest, paw print, haystack, fence, mailbox, bench, fountain, well
    `),
  },
} as const satisfies Record<string, WordPack>;

export type PackId = keyof typeof WORD_PACKS;
export const DEFAULT_PACK: PackId = "default";

/** The words of a pack. A pack that was taken out again falls back to the default one. */
export function wordsOf(pack: unknown): string[] {
  const id = typeof pack === "string" && Object.hasOwn(WORD_PACKS, pack) ? pack as PackId : DEFAULT_PACK;
  return [...WORD_PACKS[id].words];
}
