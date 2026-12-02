-- 003_demo.sql — demonstration archive of central Ankara
--
-- Every place below is an invented venue: its description starts with
-- "[demo]". Names, dates, coordinates and numbers are made up; only the
-- neighbourhoods, districts and street names are real. Dates the archive would
-- not know stay unknown (NULL) or are given as wide windows.
--
-- Period notation used by the helpers (end dates are exclusive: the first day
-- the thing no longer existed):
--   'exact 1958-10-01 2008-06-01'   known start and end
--   'exact 2009-10-01 open'         known start, still open
--   'fuzzy a b c d [open]'          start somewhere in [a, b], end somewhere in
--                                   [c, d]; '?' = unknown bound; 'open' = known
--                                   not to have ended
--   'unknown'                       nothing known
--
-- Places and submissions are inserted pending and reviewed by a curator, so
-- the review triggers write the moderation log as they would in use.

-- ---------------------------------------------------------------------------
-- Loading helpers (session-local; they disappear when the script ends)
-- ---------------------------------------------------------------------------
CREATE TEMP TABLE seed_place      (key text PRIMARY KEY, place_id      bigint NOT NULL);
CREATE TEMP TABLE seed_submission (key text PRIMARY KEY, submission_id bigint NOT NULL);

CREATE FUNCTION pg_temp.uid(p_username text) RETURNS bigint
LANGUAGE sql AS $$ SELECT user_id FROM app_user WHERE username = p_username $$;

CREATE FUNCTION pg_temp.pid(p_key text) RETURNS bigint
LANGUAGE sql AS $$ SELECT place_id FROM seed_place WHERE key = p_key $$;

CREATE FUNCTION pg_temp.nid(p_name text) RETURNS bigint
LANGUAGE sql AS $$ SELECT neighbourhood_id FROM neighbourhood WHERE name = p_name $$;

CREATE FUNCTION pg_temp.tid(p_code text) RETURNS bigint
LANGUAGE sql AS $$ SELECT place_type_id FROM place_type WHERE code = p_code $$;

-- Turns the period notation into the six temporal columns.
CREATE FUNCTION pg_temp.span(p_spec text)
RETURNS TABLE (vp daterange, se date, sl date, ee date, el date, ongoing boolean)
LANGUAGE plpgsql AS $$
DECLARE
    w text[] := string_to_array(p_spec, ' ');
BEGIN
    IF w[1] = 'exact' THEN
        RETURN QUERY SELECT daterange(w[2]::date, CASE WHEN w[3] = 'open' THEN NULL ELSE w[3]::date END, '[)'),
                            NULL::date, NULL::date, NULL::date, NULL::date, (w[3] = 'open');
    ELSIF w[1] = 'fuzzy' THEN
        RETURN QUERY SELECT NULL::daterange, nullif(w[2], '?')::date, nullif(w[3], '?')::date,
                            nullif(w[4], '?')::date, nullif(w[5], '?')::date, coalesce(w[6] = 'open', false);
    ELSIF w[1] = 'unknown' THEN
        RETURN QUERY SELECT NULL::daterange, NULL::date, NULL::date, NULL::date, NULL::date, false;
    ELSE
        RAISE EXCEPTION 'unknown period notation: %', p_spec;
    END IF;
END;
$$;

-- A new pending place with its lifetime. Contributors take turns as authors.
CREATE FUNCTION pg_temp.new_place(p_key text, p_description text, p_span text) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
    v_author bigint := pg_temp.uid((ARRAY['contributor', 'burak', 'zeynep', 'kemal'])
                                   [1 + (SELECT count(*) FROM seed_place)::int % 4]);
    v_id     bigint;
BEGIN
    INSERT INTO place (description, created_by, valid_period, start_earliest, start_latest,
                       end_earliest, end_latest, is_ongoing)
    SELECT p_description, v_author, s.vp, s.se, s.sl, s.ee, s.el, s.ongoing
    FROM pg_temp.span(p_span) s
    RETURNING place_id INTO v_id;
    INSERT INTO seed_place VALUES (p_key, v_id);
END;
$$;

CREATE FUNCTION pg_temp.add_name(p_key text, p_name text, p_span text, p_primary boolean DEFAULT true) RETURNS void
LANGUAGE sql AS $$
    INSERT INTO place_name (place_id, name, is_primary, created_by, valid_period, start_earliest,
                            start_latest, end_earliest, end_latest, is_ongoing)
    SELECT pg_temp.pid(p_key), p_name, p_primary, p.created_by, s.vp, s.se, s.sl, s.ee, s.el, s.ongoing
    FROM place p, pg_temp.span(p_span) s
    WHERE p.place_id = pg_temp.pid(p_key)
$$;

CREATE FUNCTION pg_temp.add_address(p_key text, p_address text, p_neighbourhood text,
                                    p_lat double precision, p_lon double precision, p_span text) RETURNS void
LANGUAGE sql AS $$
    INSERT INTO place_address (place_id, address_text, neighbourhood_id, latitude, longitude, created_by,
                               valid_period, start_earliest, start_latest, end_earliest, end_latest, is_ongoing)
    SELECT pg_temp.pid(p_key), p_address, pg_temp.nid(p_neighbourhood), p_lat, p_lon, p.created_by,
           s.vp, s.se, s.sl, s.ee, s.el, s.ongoing
    FROM place p, pg_temp.span(p_span) s
    WHERE p.place_id = pg_temp.pid(p_key)
$$;

CREATE FUNCTION pg_temp.add_type(p_key text, p_type text, p_span text) RETURNS void
LANGUAGE sql AS $$
    INSERT INTO place_type_assignment (place_id, place_type_id, created_by, valid_period, start_earliest,
                                       start_latest, end_earliest, end_latest, is_ongoing)
    SELECT pg_temp.pid(p_key), pg_temp.tid(p_type), p.created_by, s.vp, s.se, s.sl, s.ee, s.el, s.ongoing
    FROM place p, pg_temp.span(p_span) s
    WHERE p.place_id = pg_temp.pid(p_key)
$$;

-- The common case: one name, one address and one type, all valid for the
-- whole lifetime of the place.
CREATE FUNCTION pg_temp.simple_place(p_key text, p_name text, p_type text, p_neighbourhood text,
                                     p_address text, p_lat double precision, p_lon double precision,
                                     p_span text, p_description text) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
    PERFORM pg_temp.new_place(p_key, '[demo] ' || p_description, p_span);
    PERFORM pg_temp.add_name(p_key, p_name, p_span);
    PERFORM pg_temp.add_address(p_key, p_address, p_neighbourhood, p_lat, p_lon, p_span);
    PERFORM pg_temp.add_type(p_key, p_type, p_span);
END;
$$;

-- ---------------------------------------------------------------------------
-- Cinemas of Kızılay, 1950–2020: six open in 2007, one by 2020
-- ---------------------------------------------------------------------------
-- Exact start and end.
SELECT pg_temp.simple_place('gulistan', 'Gülistan Sineması', 'cinema', 'Kızılay',
    'Atatürk Bulvarı, Kızılay', 39.9212, 32.8536, 'exact 1958-10-01 2008-06-01',
    'Single-screen boulevard cinema, closed in mid-2008.');

-- Uncertain start and end, and a rename whose date is only known to the
-- window of a few years.
SELECT pg_temp.new_place('mehtap', '[demo] Cinema known to have opened in the first half of the 1960s and closed around 2010–2011.',
    'fuzzy 1962-01-01 1966-12-31 2010-01-01 2011-12-31');
SELECT pg_temp.add_name('mehtap', 'Mehtap Sineması',   'fuzzy 1962-01-01 1966-12-31 1988-01-01 1991-12-31');
SELECT pg_temp.add_name('mehtap', 'Mehtap Sinemaları', 'fuzzy 1988-01-01 1991-12-31 2010-01-01 2011-12-31');
SELECT pg_temp.add_address('mehtap', 'Kızılay', 'Kızılay', 39.9201, 32.8549, 'fuzzy 1962-01-01 1966-12-31 2010-01-01 2011-12-31');
SELECT pg_temp.add_type('mehtap', 'cinema', 'fuzzy 1962-01-01 1966-12-31 2010-01-01 2011-12-31');

-- Three names over its life.
SELECT pg_temp.new_place('yesilay', '[demo] Cinema that was renamed twice and ended as a four-screen venue before closing in 2013.',
    'exact 1971-03-01 2013-01-01');
SELECT pg_temp.add_name('yesilay', 'Yeşilay Sineması',       'exact 1971-03-01 1998-01-01');
SELECT pg_temp.add_name('yesilay', 'Yeşilay Sinema Merkezi', 'exact 1998-01-01 2005-09-01');
SELECT pg_temp.add_name('yesilay', 'Yeşilay 4 Salon',        'exact 2005-09-01 2013-01-01');
SELECT pg_temp.add_address('yesilay', 'Kızılay', 'Kızılay', 39.9196, 32.8562, 'exact 1971-03-01 2013-01-01');
SELECT pg_temp.add_type('yesilay', 'cinema', 'exact 1971-03-01 2013-01-01');

-- Opening only known to a decade; the end is an exact day.
SELECT pg_temp.simple_place('papatya', 'Papatya Sineması', 'cinema', 'Kızılay',
    'Kızılay', 39.9223, 32.8523, 'fuzzy 1950-01-01 1959-12-31 2016-01-01 2016-01-01',
    'Cinema opened sometime in the 1950s; its closing day is recorded.');

-- A cinema that became a game arcade in 2012 and closed in 2019.
SELECT pg_temp.new_place('gokkusagi', '[demo] Cinema converted into a game arcade in 2012.', 'exact 1979-09-01 2019-07-01');
SELECT pg_temp.add_name('gokkusagi', 'Gökkuşağı Sineması',    'exact 1979-09-01 2012-02-01');
SELECT pg_temp.add_name('gokkusagi', 'Gökkuşağı Oyun Salonu', 'exact 2012-02-01 2019-07-01');
SELECT pg_temp.add_address('gokkusagi', 'Kızılay', 'Kızılay', 39.9217, 32.8566, 'exact 1979-09-01 2019-07-01');
SELECT pg_temp.add_type('gokkusagi', 'cinema', 'exact 1979-09-01 2012-02-01');
SELECT pg_temp.add_type('gokkusagi', 'arcade', 'exact 2012-02-01 2019-07-01');

-- A cinema that became a shopping passage in 2010 and is still open as one.
SELECT pg_temp.new_place('cinar', '[demo] Three-screen cinema turned into a shopping passage.', 'exact 1987-05-01 open');
SELECT pg_temp.add_name('cinar', 'Çınar Sinemaları', 'exact 1987-05-01 2010-09-01');
SELECT pg_temp.add_name('cinar', 'Çınar Pasajı',     'exact 2010-09-01 open');
SELECT pg_temp.add_address('cinar', 'Kızılay', 'Kızılay', 39.9187, 32.8531, 'exact 1987-05-01 open');
SELECT pg_temp.add_type('cinar', 'cinema',           'exact 1987-05-01 2010-09-01');
SELECT pg_temp.add_type('cinar', 'shopping_passage', 'exact 2010-09-01 open');

-- The one cinema still open.
SELECT pg_temp.simple_place('kizilay_sanat', 'Kızılay Sanat Sineması', 'cinema', 'Kızılay',
    'Kızılay', 39.9190, 32.8553, 'exact 2009-10-01 open',
    'Arthouse cinema, open since 2009.');

-- Submitted cinema waiting for a curator's decision.
SELECT pg_temp.simple_place('doruk', 'Doruk Sineması', 'cinema', 'Kızılay',
    'Kızılay', 39.9232, 32.8545, 'exact 1968-09-01 2014-06-01',
    'Cinema closed in mid-2014; entry awaiting review.');

-- ---------------------------------------------------------------------------
-- Bookstores and secondhand booksellers of Kızılay and Sıhhiye
-- ---------------------------------------------------------------------------
-- Two entries that may describe the same shop (similar names, 70 m apart).
SELECT pg_temp.simple_place('karanfil_kitabevi', 'Karanfil Kitabevi', 'bookstore', 'Kızılay',
    'Konur Sokak, Kızılay', 39.9185, 32.8566, 'fuzzy 1978-01-01 1983-12-31 2014-03-01 2014-03-01',
    'Bookstore opened around 1980; closing day recorded in a newspaper.');
SELECT pg_temp.add_name('karanfil_kitabevi', 'Karanfil Sahaf', 'exact 1990-01-01 open', false);
SELECT pg_temp.simple_place('karanfil_kitap_evi', 'Karanfil Kitap Evi', 'bookstore', 'Kızılay',
    'Konur Sokak, Kızılay', 39.9191, 32.8570, 'fuzzy 1979-01-01 1990-12-31 2012-01-01 2016-12-31',
    'Bookstore listed under a slightly different spelling; its dates are vague.');

SELECT pg_temp.simple_place('zumrut', 'Zümrüt Sahaf', 'bookstore', 'Kızılay',
    'Kızılay', 39.9179, 32.8583, 'exact 1993-02-01 2019-11-01',
    'Secondhand bookseller, closed in late 2019.');
SELECT pg_temp.simple_place('papirus', 'Papirüs Kitabevi', 'bookstore', 'Kızılay',
    'Kızılay', 39.9199, 32.8588, 'exact 2002-03-01 2018-09-01',
    'Independent bookstore, closed in 2018.');
SELECT pg_temp.simple_place('yeni_kitap', 'Yeni Kitap Dünyası', 'bookstore', 'Kızılay',
    'Kızılay', 39.9173, 32.8545, 'fuzzy 1990-01-01 1999-12-31 2008-01-01 2009-12-31',
    'Bookstore opened sometime in the 1990s and closed in 2008 or 2009.');
SELECT pg_temp.simple_place('sihhiye_kitap', 'Sıhhiye Kitap Çarşısı', 'bookstore', 'Sıhhiye',
    'Sıhhiye', 39.9291, 32.8532, 'exact 1988-09-01 2017-06-01',
    'Row of booksellers near the hospital quarter, closed in 2017.');

-- A bookstore that became a cafe in 2013.
SELECT pg_temp.new_place('sevgi', '[demo] Bookstore that turned into a cafe in 2013 and kept part of its book stock.', 'exact 1985-09-01 open');
SELECT pg_temp.add_name('sevgi', 'Sevgi Kitabevi',      'exact 1985-09-01 2013-05-01');
SELECT pg_temp.add_name('sevgi', 'Sevgi Kitap & Kahve', 'exact 2013-05-01 open');
SELECT pg_temp.add_address('sevgi', 'Kızılay', 'Kızılay', 39.9170, 32.8559, 'exact 1985-09-01 open');
SELECT pg_temp.add_type('sevgi', 'bookstore', 'exact 1985-09-01 2013-05-01');
SELECT pg_temp.add_type('sevgi', 'cafe',      'exact 2013-05-01 open');

-- A bookstore that moved from Kızılay to the Çankaya quarter in 2015.
SELECT pg_temp.new_place('kitap_arasi', '[demo] Bookstore that moved uphill to Çankaya in 2015.', 'exact 2003-10-01 open');
SELECT pg_temp.add_name('kitap_arasi', 'Kitap Arası', 'exact 2003-10-01 open');
SELECT pg_temp.add_address('kitap_arasi', 'Kızılay', 'Kızılay', 39.9188, 32.8548, 'exact 2003-10-01 2015-02-01');
SELECT pg_temp.add_address('kitap_arasi', 'Çankaya', 'Çankaya', 39.8993, 32.8646, 'exact 2015-02-01 open');
SELECT pg_temp.add_type('kitap_arasi', 'bookstore', 'exact 2003-10-01 open');

-- ---------------------------------------------------------------------------
-- Cafes, patisseries and arcades of Kızılay: cafes multiply after 2005
-- ---------------------------------------------------------------------------
SELECT pg_temp.simple_place('kervan_kizilay', 'Kervan Kahvesi', 'cafe', 'Kızılay',
    'Kızılay', 39.9230, 32.8510, 'exact 1996-02-01 open', 'Traditional coffee house, open since 1996.');
SELECT pg_temp.simple_place('kahve_duragi', 'Kahve Durağı', 'cafe', 'Kızılay',
    'Kızılay', 39.9205, 32.8560, 'exact 2005-04-01 open', 'Student cafe, open since 2005.');
SELECT pg_temp.add_name('kahve_duragi', 'Durak', 'exact 2005-04-01 open', false);
-- Different name, same building as Kahve Durağı.
SELECT pg_temp.simple_place('atolye12', 'Atölye 12 Kafe', 'cafe', 'Kızılay',
    'Kızılay', 39.9205, 32.8560, 'exact 2011-06-01 open', 'Cafe on another floor of the same building as Kahve Durağı.');
SELECT pg_temp.simple_place('mor_kedi', 'Mor Kedi Kafe', 'cafe', 'Kızılay',
    'Kızılay', 39.9218, 32.8575, 'exact 2009-11-01 open', 'Cafe, open since 2009.');
SELECT pg_temp.simple_place('bulvar_kahvesi', 'Bulvar Kahvesi', 'cafe', 'Kızılay',
    'Kızılay', 39.9212, 32.8541, 'fuzzy 1990-01-01 1999-12-31 ? ? open',
    'Coffee house open today; it is only known to have opened before 2000.');
SELECT pg_temp.simple_place('ucuncu_dalga', 'Üçüncü Dalga Kahve', 'cafe', 'Kızılay',
    'Kızılay', 39.9196, 32.8546, 'exact 2015-03-01 open', 'Specialty coffee shop, open since 2015.');
SELECT pg_temp.simple_place('sessiz_sokak', 'Sessiz Sokak Cafe', 'cafe', 'Kızılay',
    'Kızılay', 39.9183, 32.8573, 'exact 2021-05-01 open', 'Cafe, open since 2021.');

SELECT pg_temp.simple_place('oyun_cenneti', 'Kızılay Oyun Cenneti', 'arcade', 'Kızılay',
    'Kızılay', 39.9226, 32.8559, 'exact 1997-06-01 2009-03-01', 'Game arcade, closed in 2009.');

-- Rejected entry: no source could be found for it.
SELECT pg_temp.simple_place('sihirli', 'Sihirli Kitap Köşkü', 'bookstore', 'Kızılay',
    'Kızılay', 39.9209, 32.8537, 'unknown', 'Entry with no verifiable source; rejected.');

-- ---------------------------------------------------------------------------
-- Record shops: a merged duplicate, a shop that moved, an unknown one
-- ---------------------------------------------------------------------------
SELECT pg_temp.simple_place('dunya_plak', 'Dünya Plak', 'record_shop', 'Kızılay',
    'Kızılay', 39.9194, 32.8574, 'exact 1990-10-01 open', 'Record shop, open since 1990.');
-- Submitted again under another name; folded into Dünya Plak by a curator.
SELECT pg_temp.simple_place('plak_dunyasi', 'Plak Dünyası', 'record_shop', 'Kızılay',
    'Kızılay', 39.9195, 32.8575, 'fuzzy 1988-01-01 1992-12-31 ? ? open',
    'Second submission of the same record shop under a variant name.');

-- Moved from Bahçelievler to Kavaklıdere in 2011.
SELECT pg_temp.new_place('plak_duragi', '[demo] Record shop that moved across town in 2011.', 'exact 1992-04-01 open');
SELECT pg_temp.add_name('plak_duragi', 'Plak Durağı', 'exact 1992-04-01 open');
SELECT pg_temp.add_name('plak_duragi', 'Durak Plak',  'exact 1992-04-01 open', false);
SELECT pg_temp.add_address('plak_duragi', '7. Cadde, Bahçelievler', 'Bahçelievler', 39.9183, 32.8260, 'exact 1992-04-01 2011-09-01');
SELECT pg_temp.add_address('plak_duragi', 'Tunalı Hilmi Caddesi, Kavaklıdere', 'Kavaklıdere', 39.9060, 32.8605, 'exact 2011-09-01 open');
SELECT pg_temp.add_type('plak_duragi', 'record_shop', 'exact 1992-04-01 open');

-- Nothing is known about when this one existed.
SELECT pg_temp.new_place('ulus_plak', '[demo] Passage stall remembered only by location; no dates are known.', 'unknown');
SELECT pg_temp.add_name('ulus_plak', 'Ulus Plak Pasajı', 'unknown');
SELECT pg_temp.add_address('ulus_plak', 'Ulus', 'Ulus', 39.9421, 32.8547, 'unknown');
SELECT pg_temp.add_type('ulus_plak', 'record_shop', 'unknown');

-- ---------------------------------------------------------------------------
-- Ulus, Hamamönü and Samanpazarı (Altındağ)
-- ---------------------------------------------------------------------------
SELECT pg_temp.simple_place('hilal', 'Hilal Sineması', 'cinema', 'Ulus',
    'Ulus', 39.9420, 32.8550, 'fuzzy 1940-01-01 1949-12-31 1995-01-01 2000-12-31',
    'Cinema from the 1940s, closed between 1995 and 2000.');
SELECT pg_temp.simple_place('cumhuriyet_tiyatro', 'Cumhuriyet Tiyatro Salonu', 'theatre', 'Ulus',
    'Ulus', 39.9410, 32.8530, 'exact 1947-10-01 1986-09-01', 'Theatre hall, closed in 1986.');
SELECT pg_temp.simple_place('gun_pastanesi', 'Gün Pastanesi', 'patisserie', 'Ulus',
    'Ulus', 39.9414, 32.8561, 'exact 1952-03-01 open', 'Patisserie, open since 1952.');
SELECT pg_temp.simple_place('tashan_cay', 'Taşhan Çay Bahçesi', 'cafe', 'Ulus',
    'Ulus', 39.9402, 32.8573, 'fuzzy ? 1975-12-31 ? ? open',
    'Tea garden open today; known only to have existed by 1975.');
SELECT pg_temp.simple_place('hamam_cay', 'Hamamönü Çay Evi', 'cafe', 'Hamamönü',
    'Hamamönü', 39.9390, 32.8612, 'exact 2013-05-01 open', 'Tea house opened after the quarter was restored.');
SELECT pg_temp.simple_place('eski_ankara', 'Eski Ankara Kahvesi', 'cafe', 'Hamamönü',
    'Hamamönü', 39.9387, 32.8619, 'exact 2014-09-01 open', 'Coffee house, open since 2014.');
SELECT pg_temp.simple_place('saman_lokanta', 'Samanpazarı Lokantası', 'restaurant', 'Samanpazarı',
    'Samanpazarı', 39.9385, 32.8641, 'fuzzy 1960-01-01 1969-12-31 ? ? open', 'Restaurant open today; opened in the 1960s.');

-- ---------------------------------------------------------------------------
-- Sıhhiye
-- ---------------------------------------------------------------------------
-- Opening on a known day, closing sometime between 2005 and 2007.
SELECT pg_temp.simple_place('yildirim', 'Yıldırım Sineması', 'cinema', 'Sıhhiye',
    'Sıhhiye', 39.9296, 32.8539, 'fuzzy 1974-05-01 1974-05-01 2005-01-01 2007-12-31',
    'Cinema opened on a recorded day; closing is only known to the window of 2005–2007.');
SELECT pg_temp.simple_place('sihhiye_sahne', 'Sıhhiye Sahne', 'theatre', 'Sıhhiye',
    'Sıhhiye', 39.9281, 32.8548, 'exact 1966-11-01 2009-09-01', 'Theatre, closed in 2009.');
SELECT pg_temp.simple_place('kucuk_tiyatro', 'Küçük Tiyatro', 'theatre', 'Sıhhiye',
    'Sıhhiye', 39.9270, 32.8561, 'exact 1989-10-01 open', 'Small theatre, open since 1989.');
SELECT pg_temp.simple_place('elektra', 'Elektra Atari Salonu', 'arcade', 'Sıhhiye',
    'Sıhhiye', 39.9300, 32.8527, 'fuzzy 1984-01-01 1989-12-31 1999-01-01 2001-12-31',
    'Game arcade of the 1980s and 1990s.');

-- ---------------------------------------------------------------------------
-- Bahçelievler
-- ---------------------------------------------------------------------------
SELECT pg_temp.simple_place('yedinci_cadde', 'Yedinci Cadde Sineması', 'cinema', 'Bahçelievler',
    '7. Cadde, Bahçelievler', 39.9176, 32.8247, 'exact 1976-11-01 2004-07-01', 'Neighbourhood cinema, closed in 2004.');
SELECT pg_temp.simple_place('gul_pastanesi', 'Gül Pastanesi', 'patisserie', 'Bahçelievler',
    'Bahçelievler', 39.9187, 32.8252, 'exact 1981-05-01 open', 'Patisserie, open since 1981.');
-- Submitted by a contributor who did not find the existing entry.
SELECT pg_temp.simple_place('gul_pastane', 'Gül Pastane', 'patisserie', 'Bahçelievler',
    'Bahçelievler', 39.9190, 32.8256, 'fuzzy 1980-01-01 1985-12-31 ? ? open',
    'Possible second entry for Gül Pastanesi; entry awaiting review.');
SELECT pg_temp.simple_place('joystick', 'Joystick Salonu', 'arcade', 'Bahçelievler',
    'Bahçelievler', 39.9205, 32.8268, 'fuzzy 1991-01-01 1993-12-31 2008-01-01 2009-12-31',
    'Game arcade that opened in the early 1990s and closed around 2008.');
SELECT pg_temp.simple_place('cadde_kahve', 'Cadde Kahve', 'cafe', 'Bahçelievler',
    '7. Cadde, Bahçelievler', 39.9179, 32.8255, 'exact 2012-03-01 open', 'Cafe, open since 2012.');

-- ---------------------------------------------------------------------------
-- Kavaklıdere: cinema closed in 2009, cafes along Tunalı Hilmi from 2008
-- ---------------------------------------------------------------------------
SELECT pg_temp.simple_place('atlas', 'Atlas Sineması', 'cinema', 'Kavaklıdere',
    'Kavaklıdere', 39.9040, 32.8610, 'exact 1969-03-01 2009-02-01', 'Cinema, closed in early 2009.');
SELECT pg_temp.simple_place('tunali_kahve_evi', 'Tunalı Kahve Evi', 'cafe', 'Kavaklıdere',
    'Tunalı Hilmi Caddesi, Kavaklıdere', 39.9092, 32.8601, 'exact 2008-04-01 open', 'Cafe, open since 2008.');
-- 130 m from Tunalı Kahve Evi; a curator decided they are different places.
SELECT pg_temp.simple_place('tunali_kafe', 'Tunalı Kafe', 'cafe', 'Kavaklıdere',
    'Tunalı Hilmi Caddesi, Kavaklıdere', 39.9103, 32.8606, 'exact 2010-09-01 open', 'Cafe, open since 2010.');
SELECT pg_temp.simple_place('yesil_kose', 'Yeşil Köşe', 'cafe', 'Kavaklıdere',
    'Kavaklıdere', 39.9065, 32.8628, 'exact 2011-04-01 open', 'Cafe, open since 2011.');
SELECT pg_temp.simple_place('kugu_kahve', 'Kuğu Kahve', 'cafe', 'Kavaklıdere',
    'Kavaklıdere', 39.9017, 32.8604, 'exact 2014-06-01 open', 'Cafe, open since 2014.');
SELECT pg_temp.simple_place('akasya', 'Akasya Lokantası', 'restaurant', 'Kavaklıdere',
    'Kavaklıdere', 39.9050, 32.8622, 'exact 1984-04-01 open', 'Restaurant, open since 1984.');
-- Unknown dates, entry awaiting review.
SELECT pg_temp.simple_place('kugulu_sahaf', 'Kuğulu Sahaf', 'bookstore', 'Kavaklıdere',
    'Kavaklıdere', 39.9022, 32.8590, 'unknown',
    'Bookseller remembered near the park; no dates known, entry awaiting review.');

-- ---------------------------------------------------------------------------
-- Maltepe, Cebeci, Gaziosmanpaşa, Demetevler
-- ---------------------------------------------------------------------------
SELECT pg_temp.simple_place('anit', 'Anıt Sineması', 'cinema', 'Maltepe',
    'Maltepe', 39.9258, 32.8363, 'fuzzy 1960-01-01 1969-12-31 1996-01-01 1999-12-31',
    'Cinema opened in the 1960s, closed in the late 1990s.');
SELECT pg_temp.simple_place('maltepe_sahne', 'Maltepe Halk Sahnesi', 'theatre', 'Maltepe',
    'Maltepe', 39.9269, 32.8341, 'exact 1983-10-01 open', 'Community stage, open since 1983.');
SELECT pg_temp.simple_place('cebeci_yaz', 'Cebeci Yaz Sineması', 'cinema', 'Cebeci',
    'Cebeci', 39.9391, 32.8762, 'fuzzy 1955-01-01 1964-12-31 1990-01-01 1994-12-31',
    'Open-air summer cinema.');
SELECT pg_temp.simple_place('cebeci_akademi', 'Cebeci Akademi Kitabevi', 'bookstore', 'Cebeci',
    'Cebeci', 39.9376, 32.8749, 'exact 1990-09-01 open', 'Campus bookstore, open since 1990.');
SELECT pg_temp.simple_place('ogrenci_cay', 'Öğrenci Çay Ocağı', 'cafe', 'Cebeci',
    'Cebeci', 39.9382, 32.8771, 'fuzzy ? 2000-12-31 ? ? open', 'Student tea house open today; known only to have existed by 2000.');
SELECT pg_temp.simple_place('gazi_kafe', 'Gazi Kafe', 'cafe', 'Gaziosmanpaşa',
    'Gaziosmanpaşa', 39.8960, 32.8650, 'exact 2016-09-01 open', 'Cafe, open since 2016.');
-- Same name as the Kızılay coffee house, 8 km away: not a duplicate.
SELECT pg_temp.simple_place('kervan_demetevler', 'Kervan Kahvesi', 'cafe', 'Demetevler',
    'Demetevler', 39.9612, 32.8041, 'exact 2003-11-01 open', 'Coffee house in Demetevler, open since 2003.');

-- ---------------------------------------------------------------------------
-- Submissions: memories and sources linked to places
-- ---------------------------------------------------------------------------
CREATE FUNCTION pg_temp.new_submission(p_key text, p_user text, p_kind text, p_title text, p_body text,
                                       p_earliest date, p_latest date, p_places text[]) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
    v_id bigint;
BEGIN
    INSERT INTO submission (submitted_by, kind, title, body, source_date_earliest, source_date_latest)
    VALUES (pg_temp.uid(p_user), p_kind, p_title, '[demo] ' || p_body, p_earliest, p_latest)
    RETURNING submission_id INTO v_id;
    INSERT INTO seed_submission VALUES (p_key, v_id);
    INSERT INTO submission_place (submission_id, place_id)
    SELECT v_id, pg_temp.pid(k) FROM unnest(p_places) AS k;
END;
$$;

SELECT pg_temp.new_submission('gul_memory', 'burak', 'memory', 'Saturday matinees at the Gülistan',
    'A visitor remembers queuing for Saturday matinees and the balcony seats of the Gülistan in the 1970s.',
    '1965-01-01', '1975-12-31', ARRAY['gulistan']);
SELECT pg_temp.new_submission('yesilay_oral', 'zeynep', 'oral_account', 'The last season of the Yeşilay',
    'Account of a former projectionist about the final months before the cinema closed.',
    '2012-06-01', '2012-12-31', ARRAY['yesilay']);
SELECT pg_temp.new_submission('cinar_photo', 'contributor', 'photo', 'Çınar marquee before the conversion',
    'Photograph of the three-screen marquee taken shortly before the building became a passage.',
    '2009-01-01', '2010-08-31', ARRAY['cinar']);
SELECT pg_temp.new_submission('hilal_document', 'burak', 'document', 'Operating licence entry for the Hilal',
    'Transcript of a licence register entry naming the cinema and its operator.',
    '1948-01-01', '1952-12-31', ARRAY['hilal']);
SELECT pg_temp.new_submission('karanfil_clipping', 'zeynep', 'newspaper_clipping', 'Bookstore closes its doors after thirty years',
    'Newspaper item on the closing of the Konur Sokak bookstore, giving the closing day.',
    '2014-03-01', '2014-03-31', ARRAY['karanfil_kitabevi', 'karanfil_kitap_evi']);
SELECT pg_temp.new_submission('hamamonu_clipping', 'contributor', 'newspaper_clipping', 'Hamamönü reopens after restoration',
    'Newspaper report on the restored quarter and the first tea houses opening there.',
    '2013-01-01', '2014-12-31', ARRAY['hamam_cay', 'eski_ankara']);
SELECT pg_temp.new_submission('sevgi_document', 'contributor', 'document', 'Trade registry notice for Sevgi Kitap & Kahve',
    'Copy of a registry notice recording the change of activity from bookstore to cafe.',
    '2013-05-01', '2013-05-31', ARRAY['sevgi']);
SELECT pg_temp.new_submission('papirus_photo', 'burak', 'photo', 'Papirüs shop window, final week',
    'Photograph of the shop window with the closing-down notice.',
    '2018-08-15', '2018-09-01', ARRAY['papirus']);
SELECT pg_temp.new_submission('kervan_memory', 'zeynep', 'memory', 'Two coffee houses called Kervan',
    'A regular recalls the Kızılay coffee house and a namesake in Demetevler, run by unrelated families.',
    '1998-01-01', '2010-12-31', ARRAY['kervan_kizilay', 'kervan_demetevler']);
SELECT pg_temp.new_submission('atlas_oral', 'contributor', 'oral_account', 'Evenings at the Atlas',
    'Recollection of late shows and the walk home along Tunalı Hilmi.',
    '1985-01-01', '1999-12-31', ARRAY['atlas']);
SELECT pg_temp.new_submission('plak_memory', 'contributor', 'memory', 'Buying records in three shops',
    'A collector describes buying vinyl at the Bahçelievler shop, in Kızılay, and later after the Tunalı move.',
    '1995-01-01', '2015-12-31', ARRAY['plak_duragi', 'dunya_plak', 'plak_dunyasi']);
SELECT pg_temp.new_submission('gokkusagi_clipping', 'kemal', 'newspaper_clipping', 'Cinema becomes a game hall',
    'Newspaper item on the conversion of the Gökkuşağı into a game arcade.',
    '2012-02-01', '2012-02-29', ARRAY['gokkusagi']);

-- Submissions that will be rejected
SELECT pg_temp.new_submission('rejected_memory', 'kemal', 'memory', 'A magical bookshop',
    'A claim about a bookshop with no place, date or source that could be checked.',
    NULL, NULL, ARRAY['sihirli']);
SELECT pg_temp.new_submission('rejected_oral', 'kemal', 'oral_account', 'Second-hand story about the Mehtap',
    'Retelling of a story the narrator heard from a friend about a cinema fire.',
    NULL, NULL, ARRAY['mehtap']);
SELECT pg_temp.new_submission('rejected_photo', 'zeynep', 'photo', 'Photograph of an unidentified facade',
    'Photograph whose location could not be established.',
    NULL, NULL, ARRAY['sihirli', 'yildirim']);
SELECT pg_temp.new_submission('rejected_document', 'burak', 'document', 'Illegible licence copy',
    'Scan of a licence copy that cannot be read.',
    '1960-01-01', '1969-12-31', ARRAY['mehtap']);
SELECT pg_temp.new_submission('rejected_clipping', 'contributor', 'newspaper_clipping', 'Undated clipping about a theatre',
    'Clipping without a date or a newspaper name.',
    NULL, NULL, ARRAY['sihhiye_sahne']);

-- Submissions still waiting in the moderation queue
SELECT pg_temp.new_submission('pending_memory', 'zeynep', 'memory', 'The Kahve Durağı exam-week crowds',
    'Memory of the cafe filling up with students during exam weeks.',
    '2006-01-01', '2012-12-31', ARRAY['kahve_duragi']);
SELECT pg_temp.new_submission('pending_oral', 'burak', 'oral_account', 'The tea garden at Taşhan',
    'Account of family outings to the tea garden, with a rough idea of the years.',
    '1970-01-01', '1985-12-31', ARRAY['tashan_cay']);
SELECT pg_temp.new_submission('pending_photo', 'contributor', 'photo', 'Yıldırım marquee, last programme',
    'Photograph of the marquee with the final programme and a nearby shop.',
    '2005-01-01', '2007-12-31', ARRAY['yildirim', 'elektra']);
SELECT pg_temp.new_submission('pending_document', 'zeynep', 'document', 'Closing notice of the Doruk cinema',
    'Typed notice announcing the closing of the cinema.',
    '2014-05-01', '2014-06-30', ARRAY['doruk']);
SELECT pg_temp.new_submission('pending_clipping', 'burak', 'newspaper_clipping', 'Cinemas along the boulevard',
    'Article about the remaining cinemas on the boulevard, mentioning two venues.',
    '2014-01-01', '2014-12-31', ARRAY['doruk', 'kizilay_sanat']);
SELECT pg_temp.new_submission('pending_memory_plak', 'contributor', 'memory', 'The move of Plak Durağı to Tunalı',
    'Memory of the shop packing its crates for the move to Tunalı Hilmi.',
    '2011-08-01', '2011-09-30', ARRAY['plak_duragi']);
SELECT pg_temp.new_submission('pending_photo_ulus', 'zeynep', 'photo', 'The passage stall in Ulus',
    'Photograph of a stall selling records in an Ulus passage; the year is unknown.',
    NULL, NULL, ARRAY['ulus_plak']);

-- ---------------------------------------------------------------------------
-- Review: curators decide places and submissions
-- ---------------------------------------------------------------------------
-- Everything is approved except the entries awaiting review and the rejected one.
UPDATE place p
SET review_status = 'approved',
    reviewed_by = pg_temp.uid(CASE WHEN p.place_id % 2 = 0 THEN 'curator' ELSE 'elif' END)
WHERE p.place_id IN (SELECT place_id FROM seed_place
                     WHERE key NOT IN ('doruk', 'gul_pastane', 'plak_dunyasi', 'kugulu_sahaf', 'sihirli'));

UPDATE place SET review_status = 'rejected', reviewed_by = pg_temp.uid('elif')
WHERE place_id = pg_temp.pid('sihirli');

CREATE FUNCTION pg_temp.review_submission(p_key text, p_status text, p_reviewer text, p_note text DEFAULT NULL) RETURNS void
LANGUAGE sql AS $$
    UPDATE submission
    SET status = p_status, reviewed_by = pg_temp.uid(p_reviewer), review_note = p_note
    WHERE submission_id = (SELECT submission_id FROM seed_submission WHERE key = p_key)
$$;

SELECT pg_temp.review_submission('gul_memory',         'approved', 'curator');
SELECT pg_temp.review_submission('yesilay_oral',       'approved', 'elif', 'Narrator identified; consistent with the closing year.');
SELECT pg_temp.review_submission('cinar_photo',        'approved', 'curator');
SELECT pg_temp.review_submission('hilal_document',     'approved', 'elif', 'Register entry matches the cinema name.');
SELECT pg_temp.review_submission('karanfil_clipping',  'approved', 'curator', 'Closing day taken from the item.');
SELECT pg_temp.review_submission('hamamonu_clipping',  'approved', 'elif');
SELECT pg_temp.review_submission('sevgi_document',     'approved', 'curator');
SELECT pg_temp.review_submission('papirus_photo',      'approved', 'elif');
SELECT pg_temp.review_submission('kervan_memory',      'approved', 'curator');
SELECT pg_temp.review_submission('atlas_oral',         'approved', 'elif');
SELECT pg_temp.review_submission('plak_memory',        'approved', 'curator');
SELECT pg_temp.review_submission('gokkusagi_clipping', 'approved', 'elif');

SELECT pg_temp.review_submission('rejected_memory',   'rejected', 'curator', 'No place, date or source that can be checked.');
SELECT pg_temp.review_submission('rejected_oral',     'rejected', 'elif',    'Second-hand account; ask the narrator to contribute directly.');
SELECT pg_temp.review_submission('rejected_photo',    'rejected', 'curator', 'Location cannot be established.');
SELECT pg_temp.review_submission('rejected_document', 'rejected', 'elif',    'Scan is unreadable; please upload a better copy.');
SELECT pg_temp.review_submission('rejected_clipping', 'rejected', 'curator', 'No date or newspaper name.');

-- ---------------------------------------------------------------------------
-- Collections
-- ---------------------------------------------------------------------------
INSERT INTO collection (title, description, created_by, created_at, is_published, published_at) VALUES
    ('Cinemas of Kızılay, 1950–2020',
     'The cinemas around Atatürk Bulvarı and what became of them.',
     pg_temp.uid('curator'), '2025-10-20 11:00:00+03', true, '2025-11-04 09:30:00+03'),
    ('Bookstores and secondhand booksellers',
     'Bookstores of Kızılay, Sıhhiye and Cebeci, open and closed.',
     pg_temp.uid('elif'),    '2025-10-28 15:00:00+03', true, '2025-11-12 10:00:00+03');
INSERT INTO collection (title, description, created_by) VALUES
    ('Record shops (draft)', 'Work in progress: record shops and the moves between them.', pg_temp.uid('curator'));

CREATE FUNCTION pg_temp.collect(p_title text, p_key text, p_adder text, p_note text DEFAULT NULL) RETURNS void
LANGUAGE sql AS $$
    INSERT INTO collection_place (collection_id, place_id, added_by, note)
    SELECT c.collection_id, pg_temp.pid(p_key), pg_temp.uid(p_adder), p_note
    FROM collection c WHERE c.title = p_title
$$;

SELECT pg_temp.collect('Cinemas of Kızılay, 1950–2020', 'gulistan',      'curator', 'Closed in 2008; the earliest of the group to go.');
SELECT pg_temp.collect('Cinemas of Kızılay, 1950–2020', 'mehtap',            'curator', 'Opening and closing are only known to within a few years.');
SELECT pg_temp.collect('Cinemas of Kızılay, 1950–2020', 'yesilay',       'curator', 'Renamed twice; ended as a four-screen venue.');
SELECT pg_temp.collect('Cinemas of Kızılay, 1950–2020', 'papatya',       'curator');
SELECT pg_temp.collect('Cinemas of Kızılay, 1950–2020', 'gokkusagi',     'curator', 'Became a game arcade before closing.');
SELECT pg_temp.collect('Cinemas of Kızılay, 1950–2020', 'cinar',         'curator', 'Now a shopping passage.');
SELECT pg_temp.collect('Cinemas of Kızılay, 1950–2020', 'kizilay_sanat', 'curator');

SELECT pg_temp.collect('Bookstores and secondhand booksellers', 'karanfil_kitabevi',  'elif', 'See also the entry under the spelling Karanfil Kitap Evi.');
SELECT pg_temp.collect('Bookstores and secondhand booksellers', 'karanfil_kitap_evi', 'elif');
SELECT pg_temp.collect('Bookstores and secondhand booksellers', 'zumrut',             'elif');
SELECT pg_temp.collect('Bookstores and secondhand booksellers', 'sevgi',              'elif', 'Became a cafe in 2013.');
SELECT pg_temp.collect('Bookstores and secondhand booksellers', 'kitap_arasi',        'elif', 'Moved from Kızılay to Çankaya in 2015.');
SELECT pg_temp.collect('Bookstores and secondhand booksellers', 'papirus',            'elif');
SELECT pg_temp.collect('Bookstores and secondhand booksellers', 'sihhiye_kitap',      'elif');
SELECT pg_temp.collect('Bookstores and secondhand booksellers', 'cebeci_akademi',     'elif');

SELECT pg_temp.collect('Record shops (draft)', 'plak_duragi',  'curator', 'Moved from Bahçelievler to Kavaklıdere in 2011.');
SELECT pg_temp.collect('Record shops (draft)', 'dunya_plak',   'curator');
SELECT pg_temp.collect('Record shops (draft)', 'plak_dunyasi', 'curator', 'Probably the same shop as Dünya Plak.');
SELECT pg_temp.collect('Record shops (draft)', 'ulus_plak',    'curator', 'No dates known.');

-- ---------------------------------------------------------------------------
-- Subtype details for cinemas: screens and seats
-- ---------------------------------------------------------------------------
SELECT add_detail_field(pg_temp.tid('cinema'), field_id, pg_temp.uid('admin'))
FROM detail_field_catalog WHERE column_name IN ('screen_count', 'seat_capacity')
ORDER BY field_id;

CREATE FUNCTION pg_temp.cinema_detail(p_key text, p_field text, p_value text) RETURNS void
LANGUAGE sql AS $$
    SELECT set_place_detail(pg_temp.pid(p_key), pg_temp.tid('cinema'), field_id, p_value)
    FROM detail_field_catalog WHERE column_name = p_field
$$;

SELECT pg_temp.cinema_detail('gulistan',      'screen_count',  '1');
SELECT pg_temp.cinema_detail('gulistan',      'seat_capacity', '1100');
SELECT pg_temp.cinema_detail('yesilay',       'screen_count',  '4');
SELECT pg_temp.cinema_detail('yesilay',       'seat_capacity', '820');
SELECT pg_temp.cinema_detail('cinar',         'screen_count',  '3');
SELECT pg_temp.cinema_detail('cinar',         'seat_capacity', '640');
SELECT pg_temp.cinema_detail('gokkusagi',     'seat_capacity', '650');
SELECT pg_temp.cinema_detail('kizilay_sanat', 'screen_count',  '3');
SELECT pg_temp.cinema_detail('kizilay_sanat', 'seat_capacity', '420');
SELECT pg_temp.cinema_detail('atlas',         'screen_count',  '1');

-- ---------------------------------------------------------------------------
-- Duplicate decisions
-- ---------------------------------------------------------------------------
-- The two Tunalı cafes are close and similarly named, but are different places.
INSERT INTO duplicate_dismissal (place_a_id, place_b_id, dismissed_by, dismissed_at)
SELECT least(pg_temp.pid('tunali_kahve_evi'), pg_temp.pid('tunali_kafe')),
       greatest(pg_temp.pid('tunali_kahve_evi'), pg_temp.pid('tunali_kafe')),
       pg_temp.uid('curator'), '2025-09-22 10:15:00+03';

-- A duplicate submission folded into the existing record: Plak Dünyası (pending)
-- into Dünya Plak (approved).
SELECT merge_places(pg_temp.pid('plak_dunyasi'), pg_temp.pid('dunya_plak'), pg_temp.uid('curator'),
                    'Same shop submitted under a variant name; kept as an alias.');

-- ---------------------------------------------------------------------------
-- Moderation log of 2025 (last year's entries, kept in their own partition)
-- ---------------------------------------------------------------------------
INSERT INTO moderation_log (logged_at, actor_id, action, target_kind, target_id, note) VALUES
    ('2025-01-12 10:10:00+03', pg_temp.uid('admin'),   'role_changed',         'user',  pg_temp.uid('curator'), 'contributor -> curator'),
    ('2025-01-12 10:40:00+03', pg_temp.uid('admin'),   'role_changed',         'user',  pg_temp.uid('elif'),    'contributor -> curator'),
    ('2025-09-22 10:15:00+03', pg_temp.uid('curator'), 'duplicate_dismissed',  'place',
        least(pg_temp.pid('tunali_kahve_evi'), pg_temp.pid('tunali_kafe')), 'Different cafes, 130 m apart'),
    ('2025-11-04 09:30:00+03', pg_temp.uid('curator'), 'collection_published', 'collection',
        (SELECT collection_id FROM collection WHERE title = 'Cinemas of Kızılay, 1950–2020'), NULL),
    ('2025-11-12 10:00:00+03', pg_temp.uid('elif'),    'collection_published', 'collection',
        (SELECT collection_id FROM collection WHERE title = 'Bookstores and secondhand booksellers'), NULL),
    ('2025-12-15 14:00:00+03', pg_temp.uid('admin'),   'partition_created',    'system', NULL, 'moderation_log_2026'),
    ('2025-12-15 14:01:00+03', pg_temp.uid('admin'),   'partition_created',    'system', NULL, 'moderation_log_2027');

-- ---------------------------------------------------------------------------
-- Report views: the list of closed cinemas is published now. The cinema
-- submitted above is still pending, so it appears once approved and refreshed.
-- ---------------------------------------------------------------------------
SELECT publish_report_view('closed_cinemas', pg_temp.uid('admin'));

DROP TABLE seed_place;
DROP TABLE seed_submission;
