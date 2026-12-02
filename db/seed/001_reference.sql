-- 001_reference.sql — districts and neighbourhoods of central Ankara, place types

-- ---------------------------------------------------------------------------
-- Districts (ilçe) and neighbourhoods or quarters (mahalle / semt) of central
-- Ankara that the archive covers
-- ---------------------------------------------------------------------------
INSERT INTO neighbourhood (district, name) VALUES
    ('Çankaya',    'Kızılay'),
    ('Çankaya',    'Sıhhiye'),
    ('Çankaya',    'Bahçelievler'),
    ('Çankaya',    'Kavaklıdere'),
    ('Çankaya',    'Maltepe'),
    ('Çankaya',    'Çankaya'),
    ('Çankaya',    'Kurtuluş'),
    ('Çankaya',    'Gaziosmanpaşa'),
    ('Altındağ',   'Ulus'),
    ('Altındağ',   'Hamamönü'),
    ('Altındağ',   'Samanpazarı'),
    ('Mamak',      'Cebeci'),
    ('Yenimahalle', 'Demetevler');

-- ---------------------------------------------------------------------------
-- Place types. Detail fields for a type are added later by an administrator.
-- ---------------------------------------------------------------------------
INSERT INTO place_type (code, name) VALUES
    ('cinema',           'Cinema'),
    ('theatre',          'Theatre'),
    ('bookstore',        'Bookstore'),
    ('record_shop',      'Record shop'),
    ('cafe',             'Cafe'),
    ('patisserie',       'Patisserie'),
    ('restaurant',       'Restaurant'),
    ('arcade',           'Game arcade'),
    ('shopping_passage', 'Shopping passage');
