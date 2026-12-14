# Third-party data used by the pipeline

## `ibb_mahalle_bina_2017.csv`
- **What:** building counts per Istanbul neighbourhood (mahalle) in 2017, by construction period and by floor band (1–4, 5–9, 9–19 floors). Used for default heights of buildings that have no `height` or `building:levels` tag (architecture §13.9, `src/districts.ts`).
- **Source:** İstanbul Büyükşehir Belediyesi Açık Veri Portalı, "Mahalle Bazlı Bina Analiz Verisi" — https://data.ibb.gov.tr/dataset/mahalle-bazli-bina-analiz-verisi (downloaded by Kaan on 14 Dec 2026).
- **Licence:** İstanbul Büyükşehir Belediyesi Açık Veri Lisansı 1.0 (commercial use allowed; attribution required; compatible with CC BY 4.0 and ODC-By). The game shows "İBB Açık Veri" next to the OpenStreetMap credit whenever these statistics are used.
- **Changes:** converted from ISO-8859-9 to UTF-8; content unchanged.
