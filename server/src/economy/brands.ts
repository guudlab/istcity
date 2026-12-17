/**
 * Real brand names players may not use for a business or a display name (architecture §22.2).
 * A business on a real building named after a real chain, hotel or bank could read as that
 * brand's own shop (trade mark, unfair competition), and a player named after one could pass
 * as its account. The list is short on purpose: well-known chains in Istanbul. Brands that are
 * also everyday Turkish words (mavi, şok, file, metro, vatan, divan, getir, garanti) are
 * left out or listed with a second word so ordinary names still pass; reports (§18.6) catch the rest.
 */
import { fold } from "./business.ts";

/** Brand names, as written; matched after folding, as whole words, with spaces optional. */
export const BRAND_NAMES: readonly string[] = [
  // Coffee, food and sweets
  "Starbucks", "McDonald's", "Burger King", "KFC", "Popeyes", "Domino's", "Pizza Hut",
  "Little Caesars", "Papa John's", "Sbarro", "Subway", "Arby's", "Carl's Jr", "Simit Sarayı", "Kahve Dünyası",
  "Gloria Jean's", "Caribou", "Espressolab", "Tchibo", "Costa Coffee", "Mado", "Tavuk Dünyası", "Baydöner",
  "Köfteci Yusuf", "Hafız Mustafa", "Güllüoğlu", "Saray Muhallebicisi", "Sultanahmet Köftecisi",
  "Pandeli", "Koska", "Ülker", "Coca Cola", "Pepsi",
  // Markets and shops
  "Migros", "Macrocenter", "CarrefourSA", "Carrefour", "A101", "BİM", "Gratis", "Watsons", "Rossmann", "Sephora",
  "MediaMarkt", "Teknosa", "IKEA", "Decathlon", "Zara", "LC Waikiki", "Koton", "DeFacto", "Boyner", "Vakko", "Beymen",
  "Nike", "Adidas", "Apple", "Samsung", "Trendyol", "Hepsiburada", "Yemeksepeti",
  // Hotels
  "Hilton", "DoubleTree", "Hampton", "Marriott", "Sheraton", "Radisson", "Ritz Carlton", "Four Seasons", "Swissotel",
  "Hyatt", "Ibis", "Novotel", "Wyndham", "Ramada", "Holiday Inn", "Crowne Plaza", "Kempinski", "Shangri La", "Mövenpick",
  // Banks, phones, fuel, transport
  "Akbank", "Garanti BBVA", "Ziraat Bankası", "Vakıfbank", "Halkbank", "Yapı Kredi", "İş Bankası", "İşbank", "Denizbank", "QNB",
  "Enpara", "HSBC", "Kuveyt Türk", "Albaraka", "Papara", "Western Union", "Turkcell", "Vodafone", "Türk Telekom",
  "Shell", "Opet", "Petrol Ofisi", "Türk Hava Yolları", "Pegasus", "Uber", "Airbnb", "Booking.com",
];

const COMPACT: ReadonlySet<string> = new Set(BRAND_NAMES.map((b) => words(b).join("")));
const LONGEST: number = Math.max(...BRAND_NAMES.map((b) => words(b).length));

function words(s: string): string[] {
  return fold(s.normalize("NFC")).replace(/['’]/g, "").split(/[^\p{L}\p{N}]+/u).filter(Boolean);
}

/**
 * The brand a name uses, or null. Matches whole words, alone or run together:
 * "Starbucks Sirkeci", "burger king", "BurgerKing", "McDonald's Kafe"; "Hiltonia" and
 * "Garantili Kafe" pass.
 */
export function brandIn(name: string): string | null {
  const w = words(String(name ?? ""));
  for (let i = 0; i < w.length; i++) {
    let run = "";
    for (let n = 1; n <= LONGEST && i + n <= w.length; n++) {
      run += w[i + n - 1];
      if (COMPACT.has(run)) return BRAND_NAMES.find((b) => words(b).join("") === run) ?? run;
    }
  }
  return null;
}
