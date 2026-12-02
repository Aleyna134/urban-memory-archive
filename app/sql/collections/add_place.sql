-- feature: collections
-- owner: Karaagac
-- category: DML
-- author: agent
-- description: Adds a place to a collection with an optional note; only an active curator or admin may.
--
-- Parameters
--   :collection_id   the collection
--   :place_id        the place to add
--   :note            why the place belongs here; NULL or blank is stored as NULL
--   :added_by        the curator or admin adding it
--
-- Result: none; the affected row count is 1 when the place was added and 0
-- when :added_by is not an active curator or admin (a contributor, a
-- deactivated account or an id that does not exist), in which case nothing is
-- written. INSERT ... SELECT ... WHERE EXISTS writes the row only when the
-- EXISTS test on app_user holds, the same test collections/set_published
-- makes for its actor.
--
-- A pending place may be added; the public page lists only public places
-- (collections/list_collection_places with :public_only), so it appears there
-- once it is approved.
--
-- Rejected by the database, not checked here:
--   the place is already in the collection   primary key (collection_id, place_id)
--                                            -> UniqueViolation
--   the place has been merged into another   trigger collection_place_reject_merged
--                                            -> CheckViolation
--   a collection or place that does not exist
--                                            foreign keys -> ForeignKeyViolation
INSERT INTO collection_place (collection_id, place_id, note, added_by)
SELECT :collection_id,
       :place_id,
       nullif(btrim(:note), ''),
       :added_by
WHERE EXISTS (SELECT 1
              FROM app_user AS adder
              WHERE adder.user_id = :added_by
                AND adder.is_active
                AND adder.role IN ('curator', 'admin'));
