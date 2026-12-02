-- 002_users.sql — demo accounts
--
-- Every account uses the password:  demo1234
-- (stored as a werkzeug scrypt hash). Change it before any real deployment.
--
-- Roles: admin (2), curator (2), contributor (3 active, 1 inactive).

INSERT INTO app_user (username, email, password_hash, role, is_active, created_at) VALUES
    ('admin',       'admin@example.org',       'scrypt:32768:8:1$BrV8Y7AMJBVRiG9H$9d7c4ea0eb963a8e6d79f1b97e5544f9b72e08a20668698f9ac4e7efeb2ce45be81d5de0c78db4236cfd547fa79532c3ddc2c2434448247f228f68c7b66c4402', 'admin',       true,  '2025-01-10 09:00:00+03'),
    ('deniz',       'deniz@example.org',       'scrypt:32768:8:1$BrV8Y7AMJBVRiG9H$9d7c4ea0eb963a8e6d79f1b97e5544f9b72e08a20668698f9ac4e7efeb2ce45be81d5de0c78db4236cfd547fa79532c3ddc2c2434448247f228f68c7b66c4402', 'admin',       true,  '2025-01-10 09:05:00+03'),
    ('curator',     'curator@example.org',     'scrypt:32768:8:1$BrV8Y7AMJBVRiG9H$9d7c4ea0eb963a8e6d79f1b97e5544f9b72e08a20668698f9ac4e7efeb2ce45be81d5de0c78db4236cfd547fa79532c3ddc2c2434448247f228f68c7b66c4402', 'curator',     true,  '2025-01-12 10:00:00+03'),
    ('elif',        'elif@example.org',        'scrypt:32768:8:1$BrV8Y7AMJBVRiG9H$9d7c4ea0eb963a8e6d79f1b97e5544f9b72e08a20668698f9ac4e7efeb2ce45be81d5de0c78db4236cfd547fa79532c3ddc2c2434448247f228f68c7b66c4402', 'curator',     true,  '2025-01-12 10:30:00+03'),
    ('contributor', 'contributor@example.org', 'scrypt:32768:8:1$BrV8Y7AMJBVRiG9H$9d7c4ea0eb963a8e6d79f1b97e5544f9b72e08a20668698f9ac4e7efeb2ce45be81d5de0c78db4236cfd547fa79532c3ddc2c2434448247f228f68c7b66c4402', 'contributor', true,  '2025-02-03 14:00:00+03'),
    ('burak',       'burak@example.org',       'scrypt:32768:8:1$BrV8Y7AMJBVRiG9H$9d7c4ea0eb963a8e6d79f1b97e5544f9b72e08a20668698f9ac4e7efeb2ce45be81d5de0c78db4236cfd547fa79532c3ddc2c2434448247f228f68c7b66c4402', 'contributor', true,  '2025-02-17 16:20:00+03'),
    ('zeynep',      'zeynep@example.org',      'scrypt:32768:8:1$BrV8Y7AMJBVRiG9H$9d7c4ea0eb963a8e6d79f1b97e5544f9b72e08a20668698f9ac4e7efeb2ce45be81d5de0c78db4236cfd547fa79532c3ddc2c2434448247f228f68c7b66c4402', 'contributor', true,  '2025-03-08 11:45:00+03'),
    ('kemal',       'kemal@example.org',       'scrypt:32768:8:1$BrV8Y7AMJBVRiG9H$9d7c4ea0eb963a8e6d79f1b97e5544f9b72e08a20668698f9ac4e7efeb2ce45be81d5de0c78db4236cfd547fa79532c3ddc2c2434448247f228f68c7b66c4402', 'contributor', false, '2025-03-20 18:10:00+03');
