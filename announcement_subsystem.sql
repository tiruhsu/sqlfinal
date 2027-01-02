-- =====================================================================
-- 高雄大學設備管理系統 - 公告子系統 (MySQL 8.4)
--
--   檢視表    v_announcement_detail
--   預存程序  sp_list_announcements、sp_create_announcement、
--             sp_update_announcement、sp_delete_announcement
-- =====================================================================
SET NAMES utf8mb4 COLLATE utf8mb4_unicode_ci;
USE `app_db`;

CREATE OR REPLACE VIEW `v_announcement_detail` AS
SELECT
    a.`announcement_id`,
    a.`announcement_type`,
    a.`title`,
    a.`content`,
    a.`publish_date`,
    a.`effective_date`,
    a.`expiry_date`,
    a.`publisher_id`,
    u.`name` AS `publisher_name`,
    (CURDATE() BETWEEN a.`effective_date` AND a.`expiry_date`) AS `is_effective`
FROM `ANNOUNCEMENT` AS a
JOIN `USER_ACCOUNT` AS u ON u.`user_id` = a.`publisher_id`;

DELIMITER //

DROP PROCEDURE IF EXISTS `sp_list_announcements`//
CREATE PROCEDURE `sp_list_announcements`(
    IN p_actor_id INT,
    IN p_include_all TINYINT(1)
)
BEGIN
    DECLARE v_can_manage BOOLEAN DEFAULT FALSE;
    CALL `sp_require_active_user`(p_actor_id);

    SET v_can_manage = EXISTS (SELECT 1 FROM `EQUIPMENT_MANAGER` WHERE `user_id` = p_actor_id)
                    OR EXISTS (SELECT 1 FROM `SCRAP_HANDLER` WHERE `user_id` = p_actor_id);

    SELECT *
      FROM `v_announcement_detail`
     WHERE (p_include_all = 1 AND v_can_manage)
        OR `is_effective` = 1
     ORDER BY `publish_date` DESC, `announcement_id` DESC;
END//

DROP PROCEDURE IF EXISTS `sp_create_announcement`//
CREATE PROCEDURE `sp_create_announcement`(
    IN p_actor_id INT,
    IN p_type VARCHAR(30),
    IN p_title VARCHAR(200),
    IN p_content TEXT,
    IN p_effective DATE,
    IN p_expiry DATE
)
BEGIN
    DECLARE v_title VARCHAR(200);
    DECLARE v_content TEXT;
    DECLARE v_id INT;

    CALL `sp_require_active_user`(p_actor_id);
    IF NOT (EXISTS (SELECT 1 FROM `EQUIPMENT_MANAGER` WHERE `user_id` = p_actor_id)
         OR EXISTS (SELECT 1 FROM `SCRAP_HANDLER` WHERE `user_id` = p_actor_id)) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[403] 權限不足：僅設備管理人員或報廢處理人員可發布公告';
    END IF;

    SET v_title = TRIM(COALESCE(p_title, ''));
    SET v_content = TRIM(COALESCE(p_content, ''));
    IF p_type NOT IN ('抽查時程', '報廢庫房開放', '其他重要事項') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 無效的公告類別';
    END IF;
    IF v_title = '' OR v_content = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 公告標題與內容不可為空白';
    END IF;
    IF p_effective IS NULL OR p_expiry IS NULL OR p_expiry < p_effective THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 截止日期不可早於生效日期';
    END IF;

    INSERT INTO `ANNOUNCEMENT` (
        `announcement_type`, `title`, `content`, `publish_date`, `effective_date`, `expiry_date`, `publisher_id`
    ) VALUES (
        p_type, v_title, v_content, CURDATE(), p_effective, p_expiry, p_actor_id
    );
    SET v_id = LAST_INSERT_ID();
    SELECT * FROM `v_announcement_detail` WHERE `announcement_id` = v_id;
END//

DROP PROCEDURE IF EXISTS `sp_update_announcement`//
CREATE PROCEDURE `sp_update_announcement`(
    IN p_actor_id INT,
    IN p_id INT,
    IN p_patch_json JSON
)
BEGIN
    DECLARE v_invalid INT DEFAULT 0;
    DECLARE v_pub INT;
    DECLARE v_type VARCHAR(30);
    DECLARE v_title VARCHAR(200);
    DECLARE v_content TEXT;
    DECLARE v_eff DATE;
    DECLARE v_exp DATE;

    CALL `sp_require_active_user`(p_actor_id);
    IF p_patch_json IS NULL OR JSON_TYPE(p_patch_json) <> 'OBJECT' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 修改資料必須為 JSON 物件';
    END IF;

    SELECT COUNT(*) INTO v_invalid
      FROM JSON_TABLE(JSON_KEYS(p_patch_json), '$[*]' COLUMNS (`k` VARCHAR(64) PATH '$')) AS jt
     WHERE jt.`k` NOT IN ('announcement_type', 'title', 'content', 'effective_date', 'expiry_date');
    IF v_invalid > 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 包含不允許的公告修改欄位';
    END IF;

    SELECT `publisher_id`, `announcement_type`, `title`, `content`, `effective_date`, `expiry_date`
      INTO v_pub, v_type, v_title, v_content, v_eff, v_exp
      FROM `ANNOUNCEMENT` WHERE `announcement_id` = p_id;
    IF v_pub IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[404] 查無此公告';
    END IF;
    IF v_pub <> p_actor_id THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[403] 僅原發布人員可編輯此公告';
    END IF;

    IF JSON_CONTAINS_PATH(p_patch_json, 'one', '$.announcement_type') THEN
        SET v_type = TRIM(COALESCE(JSON_UNQUOTE(JSON_EXTRACT(p_patch_json, '$.announcement_type')), ''));
        IF v_type NOT IN ('抽查時程', '報廢庫房開放', '其他重要事項') THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 無效的公告類別';
        END IF;
    END IF;
    IF JSON_CONTAINS_PATH(p_patch_json, 'one', '$.title') THEN
        SET v_title = TRIM(COALESCE(JSON_UNQUOTE(JSON_EXTRACT(p_patch_json, '$.title')), ''));
        IF v_title = '' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 公告標題不可為空白';
        END IF;
    END IF;
    IF JSON_CONTAINS_PATH(p_patch_json, 'one', '$.content') THEN
        SET v_content = TRIM(COALESCE(JSON_UNQUOTE(JSON_EXTRACT(p_patch_json, '$.content')), ''));
        IF v_content = '' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 公告內容不可為空白';
        END IF;
    END IF;
    IF JSON_CONTAINS_PATH(p_patch_json, 'one', '$.effective_date') THEN
        SET v_eff = CAST(JSON_UNQUOTE(JSON_EXTRACT(p_patch_json, '$.effective_date')) AS DATE);
    END IF;
    IF JSON_CONTAINS_PATH(p_patch_json, 'one', '$.expiry_date') THEN
        SET v_exp = CAST(JSON_UNQUOTE(JSON_EXTRACT(p_patch_json, '$.expiry_date')) AS DATE);
    END IF;
    IF v_exp < v_eff THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 截止日期不可早於生效日期';
    END IF;

    UPDATE `ANNOUNCEMENT`
       SET `announcement_type` = v_type, `title` = v_title, `content` = v_content,
           `effective_date` = v_eff, `expiry_date` = v_exp
     WHERE `announcement_id` = p_id;

    SELECT * FROM `v_announcement_detail` WHERE `announcement_id` = p_id;
END//

DROP PROCEDURE IF EXISTS `sp_delete_announcement`//
CREATE PROCEDURE `sp_delete_announcement`(
    IN p_actor_id INT,
    IN p_id INT
)
BEGIN
    DECLARE v_pub INT;
    CALL `sp_require_active_user`(p_actor_id);
    SELECT `publisher_id` INTO v_pub FROM `ANNOUNCEMENT` WHERE `announcement_id` = p_id;
    IF v_pub IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[404] 查無此公告';
    END IF;
    IF v_pub <> p_actor_id THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[403] 僅原發布人員可刪除此公告';
    END IF;
    DELETE FROM `ANNOUNCEMENT` WHERE `announcement_id` = p_id;
END//

DELIMITER ;
