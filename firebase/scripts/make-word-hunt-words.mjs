// Makes functions/words/wordHunt.txt, the dictionary of Word Hunt, from the public domain ENABLE
// word list (enable1.txt, 172,823 words):
//
//   node scripts/make-word-hunt-words.mjs path/to/enable1.txt
//
// Both the functions and the apps read that file, so a word means the same everywhere. An app that
// is already out keeps the list it came with: the server leaves out words it doesn't know, and
// that costs the player points. So rather add words than remove them.
import {readFileSync, writeFileSync} from "node:fs";

const SHORTEST = 3;
/** One for each tile. Longer ones with a Qu tile aren't worth the room. */
const LONGEST = 16;

/** Unfit for a family chat. A best word is shown on the card, so these don't count as words. */
const UNFIT = [
  // Swearing.
  /fuck/, /^(|bull|chicken|horse)shit(?!ak|tah|tim)/, /^shat$/, /cunt/, /twats?$/, /^(out|super)?bitch/, /asshole/, /^ass(es)?$/, /^arses?$/,
  /^piss/, /^cocks?$/, /^dicks?$/, /^pricks?$/, /^puss(y|ies|ier|iest)$/, /^tit(s|ties?|ty)?$/, /^boob(s|ed|ing)?$/,
  /^turds?$/, /^goddam/, /^bugger(ed|ing|ies|s|y)?$/, /^bollocks$/, /^jisms?$/, /^cums?$/, /^bastard/, /^merdes?$/,
  /^frig(s|ged|ging)$/, /^wank/,
  // Slurs.
  /^nigger/, /^negro(id|ids|es)?$/, /^renig/, /^fag(s|gy|got.*)?$/, /^faggot(s|ed|ry|ries|y)?$/, /^kikes?$/, /^spick?s?$/, /^wops?$/,
  /^dago(e?s)?$/, /^gook(s|y)?$/, /^chink(s|y)?$/, /^coons?$/, /^jew(ed|ing|s)?$/, /^goy(s|im|ish)?$/, /^heb(es?)$/,
  /^gyp(s|ped|per|pers|ping)?$/, /^g[iy]ps(y|ies)$/, /^dark(y|ies?|eys?)$/, /^abos?$/, /^squaws?$/, /^wetback/, /^honk(y|ies?|eys?)$/,
  /^rednecks?/, /^redskins?$/, /^dyke(s|d|y)?$/, /^homos?$/, /^lezz/, /^les(bo|bos)$/, /^tranny$/, /^poof(s|y|ters?|tahs?)?$/,
  /^bohunks?$/, /^wogs?$/, /^kaff?irs?$/, /^blackamoor/, /^p[iy]c+k?anin/, /^mulatto/, /^mongol(oid|oids|ism|isms)$/,
  /^yids?$/, /^sheen(y|ies?)$/, /^shi(ksa|kse)s?$/, /^sh(egetz|kotzim)$/, /^shylock/, /^gol+[iy]wog/, /^papis[tm]/, /^spaz/, /^bulldyke/, /^jigaboo/, /^cocksuck/, /^bungholes?$/, /^(octo|quad)roons?$/, /^(sambo|darkey)/,
  /^retard(s|ate|ates)?$/, /^cripples?$/,
  // Sex and violence.
  /^(gang)?rap(e|ed|er|ers|es|ing|ists?)$/, /^antirape$/, /molest/, /^incest/, /^pedophil/, /^pederast/, /porn/, /^penis/, /^pen(es|ile)$/, /^(e|in)?vagin/, /vulv/,
  /^clitor/, /^labia$/, /^scrot/, /^testicle/, /^testes$/, /^anus/, /^anal$/, /^rectums?$/, /^semens?$/, /^sperms?$/,
  /orgasm/, /^ejaculat/, /^masturbat/, /^(auto|homo|non|un|anti)?erotic/, /^slut/, /whor(e|ed|es|ing|ish|edom.*|ehouse.*|emaster.*|emonger.*|eson.*)$/,
  /^dildo/, /^condoms?$/, /^sodom/, /^hookers?$/, /^harlot/, /prostitut/, /^brothel/, /^fellat/, /^cunnili/,
  /^(pre|post|non)?coit/, /^copulat/, /^fornicat/, /^genital/, /^pub(es|ic)$/, /^hymens?$/, /^foreskin/, /^smegma/,
  /gangbang/, /^sex(ed|es|ier|iest|ily|ing|less|pots?|t|ts|y)?$/, /^homosex(es)?$/, /^suicid/, /^bimbo/, /^feces$/,
];

const [source] = process.argv.slice(2);
if (!source) {
  console.error("Usage: node scripts/make-word-hunt-words.mjs path/to/enable1.txt");
  process.exit(1);
}
const words = readFileSync(source, "utf8").split(/\r?\n/).filter((word) => (
  /^[a-z]+$/.test(word) && word.length >= SHORTEST && word.length <= LONGEST
  // The only tile with a q is Qu.
  && !/q(?!u)/.test(word)
  && !UNFIT.some((pattern) => pattern.test(word))
));
writeFileSync(new URL("../functions/words/wordHunt.txt", import.meta.url), `${[...new Set(words)].sort().join("\n")}\n`);
console.log(`${words.length} words`);
