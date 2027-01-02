-- =====================================================================
-- 高雄大學設備管理系統 - 使用者管理、登入憑證與單位管理子系統 (MySQL 8.4)
--
--   檢視表    v_user_roles
--   預存程序  驗證/Token 6、人員管理 4、個人資料 3、單位管理 2
-- =====================================================================
SET NAMES utf8mb4 COLLATE utf8mb4_unicode_ci;
USE `app_db`;

-- =====================================================================
-- 1. 檢視表 (Views)
-- =====================================================================
CREATE OR REPLACE VIEW `v_user_roles` AS
SELECT
    u.`user_id`,
    u.`name`,
    u.`job_title`,
    u.`phone`,
    u.`email`,
    u.`account`,
    u.`unit_id`,
    un.`unit_name`,
    u.`is_active`,
    (c.`user_id` IS NOT NULL) AS `is_custodian`,
    c.`person_type`,
    (m.`user_id` IS NOT NULL) AS `is_manager`,
    m.`office_ext` AS `manager_office_ext`,
    (h.`user_id` IS NOT NULL) AS `is_handler`,
    h.`office_ext` AS `handler_office_ext`
FROM `USER_ACCOUNT` AS u
JOIN `UNIT` AS un ON u.`unit_id` = un.`unit_id`
LEFT JOIN `CUSTODIAN` AS c ON u.`user_id` = c.`user_id`
LEFT JOIN `EQUIPMENT_MANAGER` AS m ON u.`user_id` = m.`user_id`
LEFT JOIN `SCRAP_HANDLER` AS h ON u.`user_id` = h.`user_id`;

-- =====================================================================
-- 2. 預存程序 (Stored Procedures)
-- =====================================================================
DELIMITER //

DROP PROCEDURE IF EXISTS `sp_require_active_user`//
CREATE PROCEDURE `sp_require_active_user`(IN p_user_id INT)
BEGIN
    DECLARE v_active TINYINT(1);
    SELECT `is_active` INTO v_active FROM `USER_ACCOUNT` WHERE `user_id` = p_user_id;
    IF v_active IS NULL OR v_active <> 1 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[401] 帳號不存在或已停用，請重新登入';
    END IF;
END//

DROP PROCEDURE IF EXISTS `sp_require_manager`//
CREATE PROCEDURE `sp_require_manager`(IN p_user_id INT)
BEGIN
    CALL `sp_require_active_user`(p_user_id);
    IF NOT EXISTS (SELECT 1 FROM `EQUIPMENT_MANAGER` WHERE `user_id` = p_user_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[403] 權限不足：需要「設備管理人員」角色';
    END IF;
END//

DROP PROCEDURE IF EXISTS `sp_get_login_user`//
CREATE PROCEDURE `sp_get_login_user`(IN p_account VARCHAR(50))
BEGIN
    SELECT `user_id`, `password_hash`, `is_active`
      FROM `USER_ACCOUNT`
     WHERE `account` = TRIM(COALESCE(p_account, ''));
END//

DROP PROCEDURE IF EXISTS `sp_create_auth_token`//
CREATE PROCEDURE `sp_create_auth_token`(
    IN p_user_id INT,
    IN p_token_hash CHAR(64),
    IN p_ttl_hours INT
)
BEGIN
    DECLARE v_expires DATETIME;
    DELETE FROM `AUTH_TOKEN` WHERE `expires_at` <= NOW();
    SET v_expires = DATE_ADD(NOW(), INTERVAL COALESCE(NULLIF(p_ttl_hours, 0), 8) HOUR);
    INSERT INTO `AUTH_TOKEN` (`token_hash`, `user_id`, `expires_at`)
    VALUES (p_token_hash, p_user_id, v_expires);
    SELECT v_expires AS `expires_at`;
END//

DROP PROCEDURE IF EXISTS `sp_resolve_auth_token`//
CREATE PROCEDURE `sp_resolve_auth_token`(IN p_token_hash CHAR(64))
BEGIN
    DECLARE v_uid INT;
    SELECT t.`user_id` INTO v_uid
      FROM `AUTH_TOKEN` AS t
      JOIN `USER_ACCOUNT` AS u ON u.`user_id` = t.`user_id`
     WHERE t.`token_hash` = p_token_hash
       AND t.`expires_at` > NOW()
       AND u.`is_active` = 1;
    IF v_uid IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[401] 登入已逾時或無效，請重新登入';
    END IF;
    SELECT * FROM `v_user_roles` WHERE `user_id` = v_uid;
END//

DROP PROCEDURE IF EXISTS `sp_revoke_auth_token`//
CREATE PROCEDURE `sp_revoke_auth_token`(IN p_token_hash CHAR(64))
BEGIN
    DELETE FROM `AUTH_TOKEN` WHERE `token_hash` = p_token_hash;
END//

DROP PROCEDURE IF EXISTS `sp_get_user_profile`//
CREATE PROCEDURE `sp_get_user_profile`(IN p_user_id INT)
BEGIN
    CALL `sp_require_active_user`(p_user_id);
    SELECT * FROM `v_user_roles` WHERE `user_id` = p_user_id;
END//

-- ---------- 管理員：人員管理 ----------
DROP PROCEDURE IF EXISTS `sp_admin_list_users`//
CREATE PROCEDURE `sp_admin_list_users`(IN p_actor_id INT)
BEGIN
    CALL `sp_require_manager`(p_actor_id);
    SELECT * FROM `v_user_roles` ORDER BY `user_id` ASC;
END//

DROP PROCEDURE IF EXISTS `sp_admin_create_user`//
CREATE PROCEDURE `sp_admin_create_user`(
    IN p_actor_id INT,
    IN p_name VARCHAR(30),
    IN p_job_title VARCHAR(30),
    IN p_phone VARCHAR(20),
    IN p_email VARCHAR(100),
    IN p_account VARCHAR(50),
    IN p_password_hash VARCHAR(255),
    IN p_unit_id INT,
    IN p_roles_json JSON
)
BEGIN
    DECLARE v_name VARCHAR(30);
    DECLARE v_job VARCHAR(30);
    DECLARE v_phone VARCHAR(20);
    DECLARE v_email VARCHAR(100);
    DECLARE v_acc VARCHAR(50);
    DECLARE v_uid INT;
    DECLARE v_has_c BOOLEAN DEFAULT FALSE;
    DECLARE v_has_m BOOLEAN DEFAULT FALSE;
    DECLARE v_has_h BOOLEAN DEFAULT FALSE;
    DECLARE v_ptype VARCHAR(10);
    DECLARE v_mext VARCHAR(20);
    DECLARE v_hext VARCHAR(20);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION, SQLSTATE '01000' BEGIN ROLLBACK; RESIGNAL; END;

    CALL `sp_require_manager`(p_actor_id);

    SET v_name = TRIM(COALESCE(p_name, ''));
    SET v_job = NULLIF(TRIM(COALESCE(p_job_title, '')), '');
    SET v_phone = NULLIF(TRIM(COALESCE(p_phone, '')), '');
    SET v_email = NULLIF(TRIM(COALESCE(p_email, '')), '');
    SET v_acc = TRIM(COALESCE(p_account, ''));

    IF v_name = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 姓名不可為空白';
    END IF;
    IF v_acc = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 登入帳號不可為空白';
    END IF;
    IF TRIM(COALESCE(p_password_hash, '')) = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 密碼不可為空白';
    END IF;
    IF p_unit_id IS NULL OR NOT EXISTS (SELECT 1 FROM `UNIT` WHERE `unit_id` = p_unit_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 所屬單位不存在';
    END IF;
    IF p_roles_json IS NULL OR JSON_TYPE(p_roles_json) <> 'OBJECT' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 角色設定必須為 JSON 物件';
    END IF;

    SET v_has_c = JSON_CONTAINS_PATH(p_roles_json, 'one', '$.custodian')
                  AND JSON_TYPE(JSON_EXTRACT(p_roles_json, '$.custodian')) = 'OBJECT';
    SET v_has_m = JSON_CONTAINS_PATH(p_roles_json, 'one', '$.manager')
                  AND JSON_TYPE(JSON_EXTRACT(p_roles_json, '$.manager')) = 'OBJECT';
    SET v_has_h = JSON_CONTAINS_PATH(p_roles_json, 'one', '$.handler')
                  AND JSON_TYPE(JSON_EXTRACT(p_roles_json, '$.handler')) = 'OBJECT';

    IF NOT (v_has_c OR v_has_m OR v_has_h) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 每位使用者至少須指派一種角色';
    END IF;

    IF v_has_c THEN
        SET v_ptype = TRIM(COALESCE(JSON_UNQUOTE(JSON_EXTRACT(p_roles_json, '$.custodian.person_type')), ''));
        IF v_ptype NOT IN ('教師', '職員') THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 財產保管人的人員類別須為「教師」或「職員」';
        END IF;
    END IF;
    IF v_has_m THEN
        SET v_mext = TRIM(COALESCE(JSON_UNQUOTE(JSON_EXTRACT(p_roles_json, '$.manager.office_ext')), ''));
        IF v_mext = '' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 設備管理人員須填寫辦公室分機';
        END IF;
    END IF;
    IF v_has_h THEN
        SET v_hext = TRIM(COALESCE(JSON_UNQUOTE(JSON_EXTRACT(p_roles_json, '$.handler.office_ext')), ''));
        IF v_hext = '' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 報廢處理人員須填寫辦公室分機';
        END IF;
    END IF;

    START TRANSACTION;
    IF EXISTS (SELECT 1 FROM `USER_ACCOUNT` WHERE `account` = v_acc FOR UPDATE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[409] 登入帳號已存在';
    END IF;

    INSERT INTO `USER_ACCOUNT` (`job_title`, `name`, `phone`, `email`, `account`, `password_hash`, `unit_id`, `is_active`)
    VALUES (v_job, v_name, v_phone, v_email, v_acc, p_password_hash, p_unit_id, 1);
    SET v_uid = LAST_INSERT_ID();

    IF v_has_c THEN
        INSERT INTO `CUSTODIAN` (`user_id`, `person_type`) VALUES (v_uid, v_ptype);
    END IF;
    IF v_has_m THEN
        INSERT INTO `EQUIPMENT_MANAGER` (`user_id`, `office_ext`, `permission`) VALUES (v_uid, v_mext, '設備抽查');
    END IF;
    IF v_has_h THEN
        INSERT INTO `SCRAP_HANDLER` (`user_id`, `office_ext`, `permission`) VALUES (v_uid, v_hext, '設備報廢');
    END IF;
    COMMIT;

    SELECT * FROM `v_user_roles` WHERE `user_id` = v_uid;
END//

DROP PROCEDURE IF EXISTS `sp_admin_update_user`//
CREATE PROCEDURE `sp_admin_update_user`(
    IN p_actor_id INT,
    IN p_user_id INT,
    IN p_patch_json JSON
)
BEGIN
    DECLARE v_invalid INT DEFAULT 0;
    DECLARE v_name VARCHAR(30);
    DECLARE v_job VARCHAR(30);
    DECLARE v_phone VARCHAR(20);
    DECLARE v_email VARCHAR(100);
    DECLARE v_unit INT;
    DECLARE v_active TINYINT(1);
    DECLARE v_roles JSON;
    DECLARE v_has_c BOOLEAN DEFAULT FALSE;
    DECLARE v_has_m BOOLEAN DEFAULT FALSE;
    DECLARE v_has_h BOOLEAN DEFAULT FALSE;
    DECLARE v_ptype VARCHAR(10);
    DECLARE v_mext VARCHAR(20);
    DECLARE v_hext VARCHAR(20);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION, SQLSTATE '01000' BEGIN ROLLBACK; RESIGNAL; END;

    CALL `sp_require_manager`(p_actor_id);

    IF p_patch_json IS NULL OR JSON_TYPE(p_patch_json) <> 'OBJECT' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 修改資料必須為 JSON 物件';
    END IF;

    SELECT COUNT(*) INTO v_invalid
      FROM JSON_TABLE(JSON_KEYS(p_patch_json), '$[*]' COLUMNS (`k` VARCHAR(64) PATH '$')) AS jt
     WHERE jt.`k` NOT IN ('name', 'job_title', 'phone', 'email', 'unit_id', 'is_active', 'roles');
    IF v_invalid > 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 包含不允許的修改欄位';
    END IF;

    START TRANSACTION;
    SELECT `name`, `job_title`, `phone`, `email`, `unit_id`, `is_active`
      INTO v_name, v_job, v_phone, v_email, v_unit, v_active
      FROM `USER_ACCOUNT` WHERE `user_id` = p_user_id FOR UPDATE;
    IF v_name IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[404] 查無此使用者';
    END IF;

    IF JSON_CONTAINS_PATH(p_patch_json, 'one', '$.name') THEN
        SET v_name = TRIM(COALESCE(JSON_UNQUOTE(JSON_EXTRACT(p_patch_json, '$.name')), ''));
        IF v_name = '' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 姓名不可為空白';
        END IF;
    END IF;
    IF JSON_CONTAINS_PATH(p_patch_json, 'one', '$.job_title') THEN
        SET v_job = IF(JSON_TYPE(JSON_EXTRACT(p_patch_json, '$.job_title')) = 'NULL', NULL,
                       NULLIF(TRIM(JSON_UNQUOTE(JSON_EXTRACT(p_patch_json, '$.job_title'))), ''));
    END IF;
    IF JSON_CONTAINS_PATH(p_patch_json, 'one', '$.phone') THEN
        SET v_phone = IF(JSON_TYPE(JSON_EXTRACT(p_patch_json, '$.phone')) = 'NULL', NULL,
                         NULLIF(TRIM(JSON_UNQUOTE(JSON_EXTRACT(p_patch_json, '$.phone'))), ''));
    END IF;
    IF JSON_CONTAINS_PATH(p_patch_json, 'one', '$.email') THEN
        SET v_email = IF(JSON_TYPE(JSON_EXTRACT(p_patch_json, '$.email')) = 'NULL', NULL,
                         NULLIF(TRIM(JSON_UNQUOTE(JSON_EXTRACT(p_patch_json, '$.email'))), ''));
    END IF;
    IF JSON_CONTAINS_PATH(p_patch_json, 'one', '$.unit_id') THEN
        SET v_unit = CAST(JSON_UNQUOTE(JSON_EXTRACT(p_patch_json, '$.unit_id')) AS SIGNED);
        IF NOT EXISTS (SELECT 1 FROM `UNIT` WHERE `unit_id` = v_unit) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 所屬單位不存在';
        END IF;
    END IF;
    IF JSON_CONTAINS_PATH(p_patch_json, 'one', '$.is_active') THEN
        SET v_active = IF(JSON_EXTRACT(p_patch_json, '$.is_active') IN (CAST('true' AS JSON), CAST('1' AS JSON)), 1, 0);
        IF p_user_id = p_actor_id AND v_active = 0 THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 不可停用自己或移除自己的管理員角色';
        END IF;
    END IF;

    UPDATE `USER_ACCOUNT`
       SET `name` = v_name, `job_title` = v_job, `phone` = v_phone,
           `email` = v_email, `unit_id` = v_unit, `is_active` = v_active
     WHERE `user_id` = p_user_id;

    IF v_active = 0 THEN
        DELETE FROM `AUTH_TOKEN` WHERE `user_id` = p_user_id;
    END IF;

    IF JSON_CONTAINS_PATH(p_patch_json, 'one', '$.roles') THEN
        SET v_roles = JSON_EXTRACT(p_patch_json, '$.roles');
        IF JSON_TYPE(v_roles) <> 'OBJECT' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 角色設定必須為 JSON 物件';
        END IF;
        SET v_has_c = JSON_CONTAINS_PATH(v_roles, 'one', '$.custodian')
                      AND JSON_TYPE(JSON_EXTRACT(v_roles, '$.custodian')) = 'OBJECT';
        SET v_has_m = JSON_CONTAINS_PATH(v_roles, 'one', '$.manager')
                      AND JSON_TYPE(JSON_EXTRACT(v_roles, '$.manager')) = 'OBJECT';
        SET v_has_h = JSON_CONTAINS_PATH(v_roles, 'one', '$.handler')
                      AND JSON_TYPE(JSON_EXTRACT(v_roles, '$.handler')) = 'OBJECT';

        IF NOT (v_has_c OR v_has_m OR v_has_h) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 每位使用者至少須指派一種角色';
        END IF;
        IF p_user_id = p_actor_id AND NOT v_has_m THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 不可停用自己或移除自己的管理員角色';
        END IF;

        IF v_has_c THEN
            SET v_ptype = TRIM(COALESCE(JSON_UNQUOTE(JSON_EXTRACT(v_roles, '$.custodian.person_type')), ''));
            IF v_ptype NOT IN ('教師', '職員') THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 財產保管人的人員類別須為「教師」或「職員」';
            END IF;
            INSERT INTO `CUSTODIAN` (`user_id`, `person_type`) VALUES (p_user_id, v_ptype)
            ON DUPLICATE KEY UPDATE `person_type` = v_ptype;
        ELSE
            IF EXISTS (SELECT 1 FROM `EQUIPMENT` WHERE `custodian_id` = p_user_id)
               OR EXISTS (SELECT 1 FROM `SCRAP_APPLICATION` WHERE `applicant_id` = p_user_id) THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[409] 此人員仍為設備保管人或報廢申請人，無法移除保管人角色';
            END IF;
            DELETE FROM `CUSTODIAN` WHERE `user_id` = p_user_id;
        END IF;

        IF v_has_m THEN
            SET v_mext = TRIM(COALESCE(JSON_UNQUOTE(JSON_EXTRACT(v_roles, '$.manager.office_ext')), ''));
            IF v_mext = '' THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 設備管理人員須填寫辦公室分機';
            END IF;
            INSERT INTO `EQUIPMENT_MANAGER` (`user_id`, `office_ext`, `permission`) VALUES (p_user_id, v_mext, '設備抽查')
            ON DUPLICATE KEY UPDATE `office_ext` = v_mext;
        ELSE
            DELETE FROM `EQUIPMENT_MANAGER` WHERE `user_id` = p_user_id;
        END IF;

        IF v_has_h THEN
            SET v_hext = TRIM(COALESCE(JSON_UNQUOTE(JSON_EXTRACT(v_roles, '$.handler.office_ext')), ''));
            IF v_hext = '' THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 報廢處理人員須填寫辦公室分機';
            END IF;
            INSERT INTO `SCRAP_HANDLER` (`user_id`, `office_ext`, `permission`) VALUES (p_user_id, v_hext, '設備報廢')
            ON DUPLICATE KEY UPDATE `office_ext` = v_hext;
        ELSE
            DELETE FROM `SCRAP_HANDLER` WHERE `user_id` = p_user_id;
        END IF;
    END IF;

    COMMIT;
    SELECT * FROM `v_user_roles` WHERE `user_id` = p_user_id;
END//

DROP PROCEDURE IF EXISTS `sp_admin_reset_password`//
CREATE PROCEDURE `sp_admin_reset_password`(
    IN p_actor_id INT,
    IN p_user_id INT,
    IN p_password_hash VARCHAR(255)
)
BEGIN
    DECLARE EXIT HANDLER FOR SQLEXCEPTION, SQLSTATE '01000' BEGIN ROLLBACK; RESIGNAL; END;
    CALL `sp_require_manager`(p_actor_id);
    IF TRIM(COALESCE(p_password_hash, '')) = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 新密碼不可為空白';
    END IF;

    START TRANSACTION;
    IF NOT EXISTS (SELECT 1 FROM `USER_ACCOUNT` WHERE `user_id` = p_user_id FOR UPDATE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[404] 查無此使用者';
    END IF;
    UPDATE `USER_ACCOUNT` SET `password_hash` = p_password_hash WHERE `user_id` = p_user_id;
    DELETE FROM `AUTH_TOKEN` WHERE `user_id` = p_user_id;
    COMMIT;
END//

-- ---------- 個人資料與密碼 ----------
DROP PROCEDURE IF EXISTS `sp_update_my_profile`//
CREATE PROCEDURE `sp_update_my_profile`(
    IN p_actor_id INT,
    IN p_phone VARCHAR(20),
    IN p_email VARCHAR(100)
)
BEGIN
    CALL `sp_require_active_user`(p_actor_id);
    UPDATE `USER_ACCOUNT`
       SET `phone` = NULLIF(TRIM(COALESCE(p_phone, '')), ''),
           `email` = NULLIF(TRIM(COALESCE(p_email, '')), '')
     WHERE `user_id` = p_actor_id;
    SELECT * FROM `v_user_roles` WHERE `user_id` = p_actor_id;
END//

DROP PROCEDURE IF EXISTS `sp_get_password_hash`//
CREATE PROCEDURE `sp_get_password_hash`(IN p_user_id INT)
BEGIN
    CALL `sp_require_active_user`(p_user_id);
    SELECT `password_hash` FROM `USER_ACCOUNT` WHERE `user_id` = p_user_id;
END//

DROP PROCEDURE IF EXISTS `sp_change_my_password`//
CREATE PROCEDURE `sp_change_my_password`(
    IN p_actor_id INT,
    IN p_new_hash VARCHAR(255)
)
BEGIN
    DECLARE EXIT HANDLER FOR SQLEXCEPTION, SQLSTATE '01000' BEGIN ROLLBACK; RESIGNAL; END;
    CALL `sp_require_active_user`(p_actor_id);
    IF TRIM(COALESCE(p_new_hash, '')) = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 新密碼不可為空白';
    END IF;
    START TRANSACTION;
    UPDATE `USER_ACCOUNT` SET `password_hash` = p_new_hash WHERE `user_id` = p_actor_id;
    DELETE FROM `AUTH_TOKEN` WHERE `user_id` = p_actor_id;
    COMMIT;
END//

-- ---------- 管理員：單位管理 ----------
DROP PROCEDURE IF EXISTS `sp_admin_create_unit`//
CREATE PROCEDURE `sp_admin_create_unit`(
    IN p_actor_id INT,
    IN p_name VARCHAR(50),
    IN p_type VARCHAR(20)
)
BEGIN
    DECLARE v_name VARCHAR(50);
    DECLARE v_id INT;
    CALL `sp_require_manager`(p_actor_id);
    SET v_name = TRIM(COALESCE(p_name, ''));
    IF v_name = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 單位名稱不可為空白';
    END IF;
    IF p_type NOT IN ('行政單位', '教學單位', '研究單位') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 單位類別須為行政單位、教學單位或研究單位';
    END IF;
    INSERT INTO `UNIT` (`unit_name`, `unit_type`) VALUES (v_name, p_type);
    SET v_id = LAST_INSERT_ID();
    SELECT `unit_id`, `unit_name`, `unit_type` FROM `UNIT` WHERE `unit_id` = v_id;
END//

DROP PROCEDURE IF EXISTS `sp_admin_update_unit`//
CREATE PROCEDURE `sp_admin_update_unit`(
    IN p_actor_id INT,
    IN p_unit_id INT,
    IN p_name VARCHAR(50),
    IN p_type VARCHAR(20)
)
BEGIN
    DECLARE v_name VARCHAR(50);
    CALL `sp_require_manager`(p_actor_id);
    IF NOT EXISTS (SELECT 1 FROM `UNIT` WHERE `unit_id` = p_unit_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[404] 查無此單位';
    END IF;
    SET v_name = TRIM(COALESCE(p_name, ''));
    IF v_name = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 單位名稱不可為空白';
    END IF;
    IF p_type NOT IN ('行政單位', '教學單位', '研究單位') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 單位類別須為行政單位、教學單位或研究單位';
    END IF;
    UPDATE `UNIT` SET `unit_name` = v_name, `unit_type` = p_type WHERE `unit_id` = p_unit_id;
    SELECT `unit_id`, `unit_name`, `unit_type` FROM `UNIT` WHERE `unit_id` = p_unit_id;
END//

DELIMITER ;
