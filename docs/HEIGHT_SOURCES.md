# Better heights and categories: sources (ROADMAP 2.10, architecture §13.9)

Status: Kaan picked **OSM POI nodes + İBB floor distribution** on 14 Dec 2026; both are built (ROADMAP 2.10) and take effect with the next OSM snapshot.

## The problem
On the whole Historical Peninsula (30 911 buildings) almost every height is a category default with a small jitter, and 95 % of buildings are plain `building=yes` ("other"). That makes the skyline flat and, with step 2.9, makes 97.5 % of buildings "eligible by type". Better data helps both the look and the later price inputs.

## Options checked

| Source | What it has for Istanbul | Licence | Fit |
|---|---|---|---|
| **OSM POI nodes** (`shop`, `amenity`, `office`, `tourism`; one more line in the Overpass query) | Shops, cafés, offices, hotels as points inside building footprints | ODbL (same as now) | **Best first step.** A point inside a footprint gives the building its category. Same source and licence, zero dependencies; needs one new snapshot run. |
| **İBB Açık Veri: mahalle bazlı bina analizi (2017)** | Per neighbourhood: counts of buildings with 1–4, 5–9 and 9–19 floors, and by construction period. Not per building. | İBB Açık Veri Lisansı (attribution) | **Good for defaults.** Draw each unknown building's floor count from its neighbourhood's real distribution (deterministic by id), so Fatih looks low-rise where it is and taller where it is. Needs neighbourhood boundaries (also İBB open data) and an attribution line next to the OSM one. |
| **Overture Maps buildings** | OSM footprints merged with ML footprints (Microsoft, Google, Esri community); `height`/levels only where a source has them, and in Istanbul that is mostly OSM itself. | ODbL | Worth a measured spike later, not now: likely little new height data here, and the download needs a tool (DuckDB or the Overture CLI) that the pipeline would not carry. |
| **Microsoft Global ML Building Footprints** | ML footprints; height estimates only in some regions (US, Western Europe, North America noted). Turkey footprints exist, heights not confirmed. | CDLA Permissive 2.0 (compatible) | Low value until heights for Turkey are confirmed. |
| **Google Open Buildings 2.5D** | Heights from satellite imagery | CC BY 4.0 or ODbL | Covers Africa, South/South-East Asia, Latin America and the Caribbean; **not Turkey**. |
| **Manual curation** (`landmarks.json`, a small `heights.json`, or tagging heights in OSM upstream) | Exactly what we choose | ODbL if contributed to OSM; our own data otherwise | Already used for 10 landmarks. Good for the 50–100 buildings players notice most. Contributing heights to OSM helps everyone and keeps one source. |

## Recommendation
1. **Now (same source):** categories from OSM POI nodes inside footprints. Expected to move a noticeable share of "other" to commercial/retail/office/hotel, especially on main streets.
2. **Next (one new source, small):** İBB neighbourhood floor distributions for buildings without `height`/`building:levels`, with an İBB attribution line. Licence text to be read in full before import.
3. **Ongoing:** extend `landmarks.json` and hand-curate heights for the most visible buildings; contribute heights to OSM where we measure them.
4. **Later spike:** Overture buildings for the peninsula, measured (how many buildings gain a height) before any import.

Eligibility (step 2.9) stays a type rule. The < 50 % purchasable share from GDD §3 is a server-side curation per district in Phase 3, whatever source we pick.

## Sources
- Overture buildings guide: https://docs.overturemaps.org/guides/buildings
- Microsoft Global ML Building Footprints: https://github.com/microsoft/globalmlbuildingfootprints
- Google Open Buildings 2.5D Temporal: https://developers.google.com/earth-engine/datasets/catalog/GOOGLE_Research_open-buildings-temporal_v1
- İBB neighbourhood building analysis (2017): https://data.ibb.gov.tr/en/dataset/mahalle-bazli-bina-analiz-verisi
