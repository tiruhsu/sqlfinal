-- =====================================================================
-- 高雄大學設備管理系統 - 設備管理與維修子系統 (MySQL 8.4)
--
--   檢視表    v_custodian_list、v_equipment_detail
--   觸發器    trg_equipment_bu、trg_maintenance_bi、trg_maintenance_bu（3 個）
--   預存程序  身分/參考 3、設備管理 5、維修管理 3，另附共用權限檢查
--
-- 前置條件（須先存在，由 init.sql 建立）：
--   UNIT、USER_ACCOUNT、CUSTODIAN、EQUIPMENT_MANAGER、SCRAP_HANDLER、
--   EQUIPMENT、EQUIPMENT_CHANGE_LOG、EQUIPMENT_MAINTENANCE
--
-- 可重複執行，不會清除資料。
-- 錯誤訊息以 [HTTP狀態碼] 前綴標記，供 PHP PDO 層精準對應 HTTP Status Code。
-- =====================================================================
SET NAMES utf8mb4 COLLATE utf8mb4_unicode_ci;
USE `app_db`;


-- =====================================================================
-- 1. 檢視表 (Views)
-- =====================================================================
CREATE OR REPLACE VIEW `v_custodian_list` AS
SELECT
    c.`user_id`,
    u.`name`,
    c.`person_type`,
    u.`unit_id`,
    un.`unit_name`
FROM `CUSTODIAN` AS c
JOIN `USER_ACCOUNT` AS u ON c.`user_id` = u.`user_id`
JOIN `UNIT` AS un ON u.`unit_id` = un.`unit_id`;

-- 設備完整詳情（含導出屬性：屆齡日期 expiry_date、是否已屆齡 is_expired）
CREATE OR REPLACE VIEW `v_equipment_detail` AS
SELECT
    e.`property_id`,
    e.`equipment_name`,
    e.`spec_model`,
    e.`purchase_date`,
    e.`useful_life_years`,
    e.`purchase_amount`,
    e.`funding_source`,
    e.`location`,
    e.`status`,
    e.`custodian_id`,
    u.`name` AS `custodian_name`,
    e.`unit_id`,
    un.`unit_name`,
    DATE_ADD(e.`purchase_date`, INTERVAL e.`useful_life_years` YEAR) AS `expiry_date`,
    (CURDATE() >= DATE_ADD(e.`purchase_date`, INTERVAL e.`useful_life_years` YEAR)) AS `is_expired`
FROM `EQUIPMENT` AS e
JOIN `USER_ACCOUNT` AS u ON e.`custodian_id` = u.`user_id`
JOIN `UNIT` AS un ON e.`unit_id` = un.`unit_id`;


-- =====================================================================
-- 2. 觸發器 (Triggers)
-- =====================================================================
DELIMITER //

-- 報廢申請中之設備禁止修改基本資料（但允許報廢審核不核可時將 status 恢復為「使用中」）
DROP TRIGGER IF EXISTS `trg_equipment_bu`//
CREATE TRIGGER `trg_equipment_bu` BEFORE UPDATE ON `EQUIPMENT` FOR EACH ROW
BEGIN
    IF OLD.`status` = '報廢申請中' AND NEW.`status` = '報廢申請中' THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = '[409] 此設備目前為「報廢申請中」，禁止修改設備資料';
    END IF;
END//

-- 維修紀錄新增檢查：驗證完工日期與狀態規則（報廢申請中鎖定由 sp_create_maintenance 把關，以便允許匯入歷史測試資料）
DROP TRIGGER IF EXISTS `trg_maintenance_bi`//
CREATE TRIGGER `trg_maintenance_bi` BEFORE INSERT ON `EQUIPMENT_MAINTENANCE` FOR EACH ROW
BEGIN
    IF NEW.`completion_date` IS NOT NULL AND NEW.`completion_date` < NEW.`repair_date` THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = '[422] 完工日期（completion_date）不得早於報修日期（repair_date）';
    END IF;
    IF NEW.`repair_status` = '已完成' AND NEW.`completion_date` IS NULL THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = '[422] 維修狀態為「已完成」時，必須填寫完工日期（completion_date）';
    END IF;
END//

-- 維修紀錄更新檢查：禁止報廢申請中設備修改維修 + 驗證完工日期與狀態規則
DROP TRIGGER IF EXISTS `trg_maintenance_bu`//
CREATE TRIGGER `trg_maintenance_bu` BEFORE UPDATE ON `EQUIPMENT_MAINTENANCE` FOR EACH ROW
BEGIN
    DECLARE v_eq_status VARCHAR(20);
    SELECT `status` INTO v_eq_status
      FROM `EQUIPMENT` WHERE `property_id` = NEW.`property_id`;
    IF v_eq_status = '報廢申請中' THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = '[409] 此設備目前為「報廢申請中」，禁止修改維修紀錄';
    END IF;
    IF NEW.`completion_date` IS NOT NULL AND NEW.`completion_date` < NEW.`repair_date` THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = '[422] 完工日期（completion_date）不得早於報修日期（repair_date）';
    END IF;
    IF NEW.`repair_status` = '已完成' AND NEW.`completion_date` IS NULL THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = '[422] 維修狀態為「已完成」時，必須填寫完工日期（completion_date）';
    END IF;
END//


-- =====================================================================
-- 3. 預存程序 (Stored Procedures)
-- =====================================================================

-- ---------- 共用：角色檢查（與抽查、報廢子系統共用） ----------
DROP PROCEDURE IF EXISTS `sp_require_role`//
CREATE PROCEDURE `sp_require_role`(IN p_user_id INT, IN p_role VARCHAR(20))
BEGIN
    DECLARE v_ok BOOLEAN DEFAULT FALSE;
    DECLARE v_msg VARCHAR(128);
    SET v_ok = CASE p_role
        WHEN '財產保管人'   THEN EXISTS (SELECT 1 FROM `CUSTODIAN` WHERE `user_id` = p_user_id)
        WHEN '設備管理人員' THEN EXISTS (SELECT 1 FROM `EQUIPMENT_MANAGER` WHERE `user_id` = p_user_id)
        WHEN '報廢處理人員' THEN EXISTS (SELECT 1 FROM `SCRAP_HANDLER` WHERE `user_id` = p_user_id)
        ELSE FALSE END;
    IF NOT v_ok THEN
        SET v_msg = CONCAT('[403] 權限不足：需要「', p_role, '」角色');
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;
END//

-- ---------- 驗證保管人身分（供 PHP PDO 認證層呼叫） ----------
DROP PROCEDURE IF EXISTS `sp_authenticate_custodian`//
CREATE PROCEDURE `sp_authenticate_custodian`(IN p_user_id INT)
BEGIN
    DECLARE v_active TINYINT(1);
    DECLARE v_person_type VARCHAR(10);

    SELECT `is_active` INTO v_active FROM `USER_ACCOUNT` WHERE `user_id` = p_user_id;
    IF v_active IS NULL OR v_active <> 1 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = '[401] 查無此使用者帳號或帳號已停用，請確認登入狀態或 X-User-Id 是否正確';
    END IF;

    SELECT `person_type` INTO v_person_type FROM `CUSTODIAN` WHERE `user_id` = p_user_id;
    IF v_person_type IS NULL THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = '[403] 此帳號不具備財產保管人（CUSTODIAN）角色權限';
    END IF;

    SELECT u.`user_id`, u.`name`, u.`account`, c.`person_type`, u.`unit_id`, un.`unit_name`
      FROM `USER_ACCOUNT` AS u
      JOIN `CUSTODIAN` AS c ON u.`user_id` = c.`user_id`
      JOIN `UNIT` AS un ON u.`unit_id` = un.`unit_id`
     WHERE u.`user_id` = p_user_id;
END//

-- ---------- 取得單位下拉選單（保管人或設備管理人員可用） ----------
DROP PROCEDURE IF EXISTS `sp_get_units`//
CREATE PROCEDURE `sp_get_units`(IN p_actor_id INT)
BEGIN
    IF NOT (EXISTS (SELECT 1 FROM `CUSTODIAN` WHERE `user_id` = p_actor_id)
         OR EXISTS (SELECT 1 FROM `EQUIPMENT_MANAGER` WHERE `user_id` = p_actor_id)) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[403] 權限不足：需要「財產保管人」或「設備管理人員」角色';
    END IF;
    SELECT `unit_id`, `unit_name`, `unit_type`
      FROM `UNIT`
     ORDER BY `unit_id` ASC;
END//

-- ---------- 取得保管人下拉選單（保管人或設備管理人員可用） ----------
DROP PROCEDURE IF EXISTS `sp_get_custodians`//
CREATE PROCEDURE `sp_get_custodians`(IN p_actor_id INT)
BEGIN
    IF NOT (EXISTS (SELECT 1 FROM `CUSTODIAN` WHERE `user_id` = p_actor_id)
         OR EXISTS (SELECT 1 FROM `EQUIPMENT_MANAGER` WHERE `user_id` = p_actor_id)) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[403] 權限不足：需要「財產保管人」或「設備管理人員」角色';
    END IF;
    SELECT `user_id`, `name`, `person_type`, `unit_id`, `unit_name`
      FROM `v_custodian_list`
     ORDER BY `user_id` ASC;
END//

-- ---------- 新增設備 ----------
DROP PROCEDURE IF EXISTS `sp_create_equipment`//
CREATE PROCEDURE `sp_create_equipment`(
    IN p_actor_id INT,
    IN p_property_id VARCHAR(30),
    IN p_equipment_name VARCHAR(100),
    IN p_spec_model VARCHAR(100),
    IN p_purchase_date DATE,
    IN p_useful_life_years INT,
    IN p_purchase_amount DECIMAL(12, 2),
    IN p_funding_source VARCHAR(50),
    IN p_location VARCHAR(100),
    IN p_unit_id INT
)
BEGIN
    DECLARE v_pid VARCHAR(30);
    DECLARE v_name VARCHAR(100);
    DECLARE v_spec VARCHAR(100);
    DECLARE v_funding VARCHAR(50);
    DECLARE v_loc VARCHAR(100);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION, SQLSTATE '01000' BEGIN ROLLBACK; RESIGNAL; END;

    CALL `sp_require_role`(p_actor_id, '財產保管人');

    SET v_pid = TRIM(COALESCE(p_property_id, ''));
    SET v_name = TRIM(COALESCE(p_equipment_name, ''));
    SET v_spec = NULLIF(TRIM(COALESCE(p_spec_model, '')), '');
    SET v_funding = TRIM(COALESCE(p_funding_source, ''));
    SET v_loc = TRIM(COALESCE(p_location, ''));

    IF v_pid = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 財產編號不可為空白';
    END IF;
    IF v_name = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 設備名稱不可為空白';
    END IF;
    IF p_purchase_date IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 購入日期不可為空';
    END IF;
    IF p_useful_life_years IS NULL OR p_useful_life_years <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 使用年限須大於 0';
    END IF;
    IF p_purchase_amount IS NULL OR p_purchase_amount < 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 購入金額須大於等於 0';
    END IF;
    IF v_funding = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 經費來源不可為空白';
    END IF;
    IF v_loc = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 存放位置不可為空白';
    END IF;
    IF p_unit_id IS NULL OR NOT EXISTS (SELECT 1 FROM `UNIT` WHERE `unit_id` = p_unit_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 所屬單位編號不存在';
    END IF;

    START TRANSACTION;
    IF EXISTS (SELECT 1 FROM `EQUIPMENT` WHERE `property_id` = v_pid FOR UPDATE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[409] 財產編號已存在，不可重複新增';
    END IF;

    INSERT INTO `EQUIPMENT` (
        `property_id`, `equipment_name`, `spec_model`, `purchase_date`,
        `useful_life_years`, `purchase_amount`, `funding_source`,
        `location`, `status`, `custodian_id`, `unit_id`
    ) VALUES (
        v_pid, v_name, v_spec, p_purchase_date,
        p_useful_life_years, p_purchase_amount, v_funding,
        v_loc, '使用中', p_actor_id, p_unit_id
    );
    COMMIT;

    SELECT * FROM `v_equipment_detail` WHERE `property_id` = v_pid;
END//

-- ---------- 查詢／搜尋本人保管之設備清單 ----------
DROP PROCEDURE IF EXISTS `sp_get_equipment_list`//
CREATE PROCEDURE `sp_get_equipment_list`(
    IN p_actor_id INT,
    IN p_property_id VARCHAR(30),
    IN p_equipment_name VARCHAR(100),
    IN p_unit_id INT,
    IN p_status VARCHAR(20),
    IN p_is_expired TINYINT
)
BEGIN
    DECLARE v_pid_kw VARCHAR(30);
    DECLARE v_name_kw VARCHAR(100);

    CALL `sp_require_role`(p_actor_id, '財產保管人');

    SET v_pid_kw = NULLIF(TRIM(COALESCE(p_property_id, '')), '');
    SET v_name_kw = NULLIF(TRIM(COALESCE(p_equipment_name, '')), '');

    SELECT *
      FROM `v_equipment_detail`
     WHERE `custodian_id` = p_actor_id
       AND (v_pid_kw IS NULL OR LOCATE(v_pid_kw, `property_id`) > 0)
       AND (v_name_kw IS NULL OR LOCATE(v_name_kw, `equipment_name`) > 0)
       AND (p_unit_id IS NULL OR `unit_id` = p_unit_id)
       AND (p_status IS NULL OR `status` = p_status)
       AND (p_is_expired IS NULL OR `is_expired` = p_is_expired)
     ORDER BY `property_id` ASC;
END//

-- ---------- 查詢單一設備詳情 ----------
DROP PROCEDURE IF EXISTS `sp_get_equipment_detail`//
CREATE PROCEDURE `sp_get_equipment_detail`(
    IN p_actor_id INT,
    IN p_property_id VARCHAR(30)
)
BEGIN
    DECLARE v_custodian INT;
    CALL `sp_require_role`(p_actor_id, '財產保管人');

    SELECT `custodian_id` INTO v_custodian
      FROM `EQUIPMENT` WHERE `property_id` = p_property_id;
    IF v_custodian IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[404] 查無此財產編號之設備';
    END IF;
    IF v_custodian <> p_actor_id THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[403] 您無權存取非本人保管之設備';
    END IF;

    SELECT * FROM `v_equipment_detail` WHERE `property_id` = p_property_id;
END//

-- ---------- 修改設備並於同 Transaction 自動寫入異動紀錄 ----------
DROP PROCEDURE IF EXISTS `sp_update_equipment`//
CREATE PROCEDURE `sp_update_equipment`(
    IN p_actor_id INT,
    IN p_property_id VARCHAR(30),
    IN p_patch_json JSON
)
BEGIN
    DECLARE v_invalid_keys INT DEFAULT 0;
    DECLARE v_old_name VARCHAR(100);
    DECLARE v_old_spec VARCHAR(100);
    DECLARE v_old_pdate DATE;
    DECLARE v_old_life INT;
    DECLARE v_old_amount DECIMAL(12, 2);
    DECLARE v_old_funding VARCHAR(50);
    DECLARE v_old_loc VARCHAR(100);
    DECLARE v_old_status VARCHAR(20);
    DECLARE v_old_custodian INT;
    DECLARE v_old_unit INT;
    DECLARE v_old_custodian_name VARCHAR(30);

    DECLARE v_new_name VARCHAR(100);
    DECLARE v_new_spec VARCHAR(100);
    DECLARE v_new_pdate DATE;
    DECLARE v_new_life INT;
    DECLARE v_new_amount DECIMAL(12, 2);
    DECLARE v_new_funding VARCHAR(50);
    DECLARE v_new_loc VARCHAR(100);
    DECLARE v_new_custodian INT;
    DECLARE v_new_unit INT;
    DECLARE v_new_custodian_name VARCHAR(30);

    DECLARE v_other_before JSON;
    DECLARE v_other_after JSON;
    DECLARE v_has_change BOOLEAN DEFAULT FALSE;
    DECLARE v_next_seq INT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION, SQLSTATE '01000' BEGIN ROLLBACK; RESIGNAL; END;

    CALL `sp_require_role`(p_actor_id, '財產保管人');

    IF p_patch_json IS NULL OR JSON_TYPE(p_patch_json) <> 'OBJECT' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 修改資料必須為 JSON 物件';
    END IF;

    SELECT COUNT(*) INTO v_invalid_keys
      FROM JSON_TABLE(JSON_KEYS(p_patch_json), '$[*]' COLUMNS (`k` VARCHAR(64) PATH '$')) AS jt
     WHERE jt.`k` NOT IN (
         'equipment_name', 'spec_model', 'purchase_date', 'useful_life_years',
         'purchase_amount', 'funding_source', 'location', 'custodian_id', 'unit_id'
     );
    IF v_invalid_keys > 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = '[422] 包含不允許或未定義的修改欄位（不可直接修改 status）';
    END IF;

    START TRANSACTION;

    SELECT `equipment_name`, `spec_model`, `purchase_date`, `useful_life_years`,
           `purchase_amount`, `funding_source`, `location`, `status`, `custodian_id`, `unit_id`
      INTO v_old_name, v_old_spec, v_old_pdate, v_old_life,
           v_old_amount, v_old_funding, v_old_loc, v_old_status, v_old_custodian, v_old_unit
      FROM `EQUIPMENT`
     WHERE `property_id` = p_property_id
       FOR UPDATE;

    IF v_old_custodian IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[404] 查無此財產編號之設備';
    END IF;
    IF v_old_custodian <> p_actor_id THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[403] 您無權存取或操作非本人保管之設備';
    END IF;
    IF v_old_status = '報廢申請中' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[409] 此設備目前為「報廢申請中」，禁止修改設備資料';
    END IF;

    -- 預設沿用舊值
    SET v_new_name = v_old_name;
    SET v_new_spec = v_old_spec;
    SET v_new_pdate = v_old_pdate;
    SET v_new_life = v_old_life;
    SET v_new_amount = v_old_amount;
    SET v_new_funding = v_old_funding;
    SET v_new_loc = v_old_loc;
    SET v_new_custodian = v_old_custodian;
    SET v_new_unit = v_old_unit;

    -- 逐欄解析與驗證
    IF JSON_CONTAINS_PATH(p_patch_json, 'one', '$.equipment_name') THEN
        IF JSON_TYPE(JSON_EXTRACT(p_patch_json, '$.equipment_name')) = 'NULL' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 欄位 equipment_name 不可設為 null';
        END IF;
        SET v_new_name = TRIM(JSON_UNQUOTE(JSON_EXTRACT(p_patch_json, '$.equipment_name')));
        IF v_new_name = '' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 設備名稱不可為空白';
        END IF;
    END IF;

    IF JSON_CONTAINS_PATH(p_patch_json, 'one', '$.spec_model') THEN
        IF JSON_TYPE(JSON_EXTRACT(p_patch_json, '$.spec_model')) = 'NULL' THEN
            SET v_new_spec = NULL;
        ELSE
            SET v_new_spec = NULLIF(TRIM(JSON_UNQUOTE(JSON_EXTRACT(p_patch_json, '$.spec_model'))), '');
        END IF;
    END IF;

    IF JSON_CONTAINS_PATH(p_patch_json, 'one', '$.purchase_date') THEN
        IF JSON_TYPE(JSON_EXTRACT(p_patch_json, '$.purchase_date')) = 'NULL' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 欄位 purchase_date 不可設為 null';
        END IF;
        SET v_new_pdate = CAST(JSON_UNQUOTE(JSON_EXTRACT(p_patch_json, '$.purchase_date')) AS DATE);
    END IF;

    IF JSON_CONTAINS_PATH(p_patch_json, 'one', '$.useful_life_years') THEN
        IF JSON_TYPE(JSON_EXTRACT(p_patch_json, '$.useful_life_years')) = 'NULL' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 欄位 useful_life_years 不可設為 null';
        END IF;
        SET v_new_life = CAST(JSON_UNQUOTE(JSON_EXTRACT(p_patch_json, '$.useful_life_years')) AS SIGNED);
        IF v_new_life <= 0 THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 使用年限須大於 0';
        END IF;
    END IF;

    IF JSON_CONTAINS_PATH(p_patch_json, 'one', '$.purchase_amount') THEN
        IF JSON_TYPE(JSON_EXTRACT(p_patch_json, '$.purchase_amount')) = 'NULL' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 欄位 purchase_amount 不可設為 null';
        END IF;
        SET v_new_amount = CAST(JSON_UNQUOTE(JSON_EXTRACT(p_patch_json, '$.purchase_amount')) AS DECIMAL(12, 2));
        IF v_new_amount < 0 THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 購入金額須大於等於 0';
        END IF;
    END IF;

    IF JSON_CONTAINS_PATH(p_patch_json, 'one', '$.funding_source') THEN
        IF JSON_TYPE(JSON_EXTRACT(p_patch_json, '$.funding_source')) = 'NULL' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 欄位 funding_source 不可設為 null';
        END IF;
        SET v_new_funding = TRIM(JSON_UNQUOTE(JSON_EXTRACT(p_patch_json, '$.funding_source')));
        IF v_new_funding = '' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 經費來源不可為空白';
        END IF;
    END IF;

    IF JSON_CONTAINS_PATH(p_patch_json, 'one', '$.location') THEN
        IF JSON_TYPE(JSON_EXTRACT(p_patch_json, '$.location')) = 'NULL' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 欄位 location 不可設為 null';
        END IF;
        SET v_new_loc = TRIM(JSON_UNQUOTE(JSON_EXTRACT(p_patch_json, '$.location')));
        IF v_new_loc = '' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 存放位置不可為空白';
        END IF;
    END IF;

    IF JSON_CONTAINS_PATH(p_patch_json, 'one', '$.unit_id') THEN
        IF JSON_TYPE(JSON_EXTRACT(p_patch_json, '$.unit_id')) = 'NULL' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 欄位 unit_id 不可設為 null';
        END IF;
        SET v_new_unit = CAST(JSON_UNQUOTE(JSON_EXTRACT(p_patch_json, '$.unit_id')) AS SIGNED);
        IF v_new_unit <> v_old_unit AND NOT EXISTS (SELECT 1 FROM `UNIT` WHERE `unit_id` = v_new_unit) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 所屬單位編號不存在';
        END IF;
    END IF;

    IF JSON_CONTAINS_PATH(p_patch_json, 'one', '$.custodian_id') THEN
        IF JSON_TYPE(JSON_EXTRACT(p_patch_json, '$.custodian_id')) = 'NULL' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 欄位 custodian_id 不可設為 null';
        END IF;
        SET v_new_custodian = CAST(JSON_UNQUOTE(JSON_EXTRACT(p_patch_json, '$.custodian_id')) AS SIGNED);
        IF v_new_custodian <> v_old_custodian THEN
            SELECT u.`name` INTO v_new_custodian_name
              FROM `CUSTODIAN` AS c
              JOIN `USER_ACCOUNT` AS u ON c.`user_id` = u.`user_id`
             WHERE c.`user_id` = v_new_custodian;
            IF v_new_custodian_name IS NULL THEN
                SIGNAL SQLSTATE '45000'
                    SET MESSAGE_TEXT = '[422] 新保管人編號不存在或不具備財產保管人資格';
            END IF;
        END IF;
    END IF;

    -- 整理「其他資料修正」JSON
    SET v_other_before = JSON_OBJECT();
    SET v_other_after = JSON_OBJECT();

    IF NOT (v_new_name <=> v_old_name) THEN
        SET v_has_change = TRUE;
        SET v_other_before = JSON_SET(v_other_before, '$.equipment_name', v_old_name);
        SET v_other_after = JSON_SET(v_other_after, '$.equipment_name', v_new_name);
    END IF;
    IF NOT (v_new_spec <=> v_old_spec) THEN
        SET v_has_change = TRUE;
        SET v_other_before = JSON_SET(v_other_before, '$.spec_model', v_old_spec);
        SET v_other_after = JSON_SET(v_other_after, '$.spec_model', v_new_spec);
    END IF;
    IF NOT (v_new_pdate <=> v_old_pdate) THEN
        SET v_has_change = TRUE;
        SET v_other_before = JSON_SET(v_other_before, '$.purchase_date', DATE_FORMAT(v_old_pdate, '%Y-%m-%d'));
        SET v_other_after = JSON_SET(v_other_after, '$.purchase_date', DATE_FORMAT(v_new_pdate, '%Y-%m-%d'));
    END IF;
    IF NOT (v_new_life <=> v_old_life) THEN
        SET v_has_change = TRUE;
        SET v_other_before = JSON_SET(v_other_before, '$.useful_life_years', v_old_life);
        SET v_other_after = JSON_SET(v_other_after, '$.useful_life_years', v_new_life);
    END IF;
    IF NOT (v_new_amount <=> v_old_amount) THEN
        SET v_has_change = TRUE;
        SET v_other_before = JSON_SET(v_other_before, '$.purchase_amount', CAST(v_old_amount AS CHAR));
        SET v_other_after = JSON_SET(v_other_after, '$.purchase_amount', CAST(v_new_amount AS CHAR));
    END IF;
    IF NOT (v_new_funding <=> v_old_funding) THEN
        SET v_has_change = TRUE;
        SET v_other_before = JSON_SET(v_other_before, '$.funding_source', v_old_funding);
        SET v_other_after = JSON_SET(v_other_after, '$.funding_source', v_new_funding);
    END IF;
    IF NOT (v_new_unit <=> v_old_unit) THEN
        SET v_has_change = TRUE;
        SET v_other_before = JSON_SET(v_other_before, '$.unit_id', v_old_unit);
        SET v_other_after = JSON_SET(v_other_after, '$.unit_id', v_new_unit);
    END IF;

    IF NOT (v_new_loc <=> v_old_loc) OR NOT (v_new_custodian <=> v_old_custodian) THEN
        SET v_has_change = TRUE;
    END IF;

    IF v_has_change THEN
        UPDATE `EQUIPMENT`
           SET `equipment_name` = v_new_name,
               `spec_model` = v_new_spec,
               `purchase_date` = v_new_pdate,
               `useful_life_years` = v_new_life,
               `purchase_amount` = v_new_amount,
               `funding_source` = v_new_funding,
               `location` = v_new_loc,
               `custodian_id` = v_new_custodian,
               `unit_id` = v_new_unit
         WHERE `property_id` = p_property_id;

        SELECT COALESCE(MAX(`change_seq`), 0) INTO v_next_seq
          FROM `EQUIPMENT_CHANGE_LOG`
         WHERE `property_id` = p_property_id;

        IF NOT (v_new_loc <=> v_old_loc) THEN
            SET v_next_seq = v_next_seq + 1;
            INSERT INTO `EQUIPMENT_CHANGE_LOG` (`property_id`, `change_seq`, `change_type`, `before_value`, `after_value`)
            VALUES (p_property_id, v_next_seq, '存放位置變更', v_old_loc, v_new_loc);
        END IF;

        IF NOT (v_new_custodian <=> v_old_custodian) THEN
            SELECT `name` INTO v_old_custodian_name FROM `USER_ACCOUNT` WHERE `user_id` = v_old_custodian;
            SET v_next_seq = v_next_seq + 1;
            INSERT INTO `EQUIPMENT_CHANGE_LOG` (`property_id`, `change_seq`, `change_type`, `before_value`, `after_value`)
            VALUES (
                p_property_id,
                v_next_seq,
                '保管人變更',
                CONCAT(v_old_custodian, ' (', v_old_custodian_name, ')'),
                CONCAT(v_new_custodian, ' (', v_new_custodian_name, ')')
            );
        END IF;

        IF JSON_LENGTH(v_other_before) > 0 THEN
            SET v_next_seq = v_next_seq + 1;
            INSERT INTO `EQUIPMENT_CHANGE_LOG` (`property_id`, `change_seq`, `change_type`, `before_value`, `after_value`)
            VALUES (
                p_property_id,
                v_next_seq,
                '其他資料修正',
                CAST(v_other_before AS CHAR),
                CAST(v_other_after AS CHAR)
            );
        END IF;
    END IF;

    COMMIT;

    SELECT * FROM `v_equipment_detail` WHERE `property_id` = p_property_id;
END//

-- ---------- 查詢單一設備異動紀錄 ----------
DROP PROCEDURE IF EXISTS `sp_get_equipment_change_logs`//
CREATE PROCEDURE `sp_get_equipment_change_logs`(
    IN p_actor_id INT,
    IN p_property_id VARCHAR(30)
)
BEGIN
    DECLARE v_custodian INT;
    CALL `sp_require_role`(p_actor_id, '財產保管人');

    SELECT `custodian_id` INTO v_custodian
      FROM `EQUIPMENT` WHERE `property_id` = p_property_id;
    IF v_custodian IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[404] 查無此財產編號之設備';
    END IF;
    IF v_custodian <> p_actor_id THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[403] 您無權存取非本人保管之設備';
    END IF;

    SELECT `property_id`, `change_seq`, `change_date`, `change_type`, `before_value`, `after_value`
      FROM `EQUIPMENT_CHANGE_LOG`
     WHERE `property_id` = p_property_id
     ORDER BY `change_seq` DESC;
END//

-- ---------- 查詢單一設備維修歷史 ----------
DROP PROCEDURE IF EXISTS `sp_get_equipment_maintenance`//
CREATE PROCEDURE `sp_get_equipment_maintenance`(
    IN p_actor_id INT,
    IN p_property_id VARCHAR(30)
)
BEGIN
    DECLARE v_custodian INT;
    CALL `sp_require_role`(p_actor_id, '財產保管人');

    SELECT `custodian_id` INTO v_custodian
      FROM `EQUIPMENT` WHERE `property_id` = p_property_id;
    IF v_custodian IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[404] 查無此財產編號之設備';
    END IF;
    IF v_custodian <> p_actor_id THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[403] 您無權存取非本人保管之設備';
    END IF;

    SELECT `repair_id`, `property_id`, `repair_date`, `fault_reason`,
           `repair_content`, `repair_status`, `completion_date`
      FROM `EQUIPMENT_MAINTENANCE`
     WHERE `property_id` = p_property_id
     ORDER BY `repair_date` DESC, `repair_id` DESC;
END//

-- ---------- 新增設備報修紀錄 ----------
DROP PROCEDURE IF EXISTS `sp_create_maintenance`//
CREATE PROCEDURE `sp_create_maintenance`(
    IN p_actor_id INT,
    IN p_property_id VARCHAR(30),
    IN p_repair_date DATE,
    IN p_fault_reason TEXT,
    IN p_repair_content TEXT,
    IN p_repair_status VARCHAR(20),
    IN p_completion_date DATE
)
BEGIN
    DECLARE v_custodian INT;
    DECLARE v_eq_status VARCHAR(20);
    DECLARE v_reason TEXT;
    DECLARE v_content TEXT;
    DECLARE v_status VARCHAR(20);
    DECLARE v_repair_id INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION, SQLSTATE '01000' BEGIN ROLLBACK; RESIGNAL; END;

    CALL `sp_require_role`(p_actor_id, '財產保管人');

    SET v_reason = TRIM(COALESCE(p_fault_reason, ''));
    SET v_content = NULLIF(TRIM(COALESCE(p_repair_content, '')), '');
    SET v_status = COALESCE(NULLIF(TRIM(COALESCE(p_repair_status, '')), ''), '待維修');

    IF p_repair_date IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 報修日期不可為空';
    END IF;
    IF v_reason = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 故障原因不可為空白';
    END IF;
    IF v_status NOT IN ('待維修', '維修中', '已完成') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 無效的維修狀態';
    END IF;

    START TRANSACTION;
    SELECT `custodian_id`, `status` INTO v_custodian, v_eq_status
      FROM `EQUIPMENT` WHERE `property_id` = p_property_id FOR UPDATE;
    IF v_custodian IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[404] 查無此財產編號之設備';
    END IF;
    IF v_custodian <> p_actor_id THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[403] 您無權存取或操作非本人保管之設備';
    END IF;
    IF v_eq_status = '報廢申請中' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[409] 此設備目前為「報廢申請中」，禁止新增維修紀錄';
    END IF;

    INSERT INTO `EQUIPMENT_MAINTENANCE` (
        `property_id`, `repair_date`, `fault_reason`, `repair_content`, `repair_status`, `completion_date`
    ) VALUES (
        p_property_id, p_repair_date, v_reason, v_content, v_status, p_completion_date
    );
    SET v_repair_id = LAST_INSERT_ID();
    COMMIT;

    SELECT `repair_id`, `property_id`, `repair_date`, `fault_reason`,
           `repair_content`, `repair_status`, `completion_date`
      FROM `EQUIPMENT_MAINTENANCE`
     WHERE `repair_id` = v_repair_id;
END//

-- ---------- 更新設備維修進度 ----------
DROP PROCEDURE IF EXISTS `sp_update_maintenance`//
CREATE PROCEDURE `sp_update_maintenance`(
    IN p_actor_id INT,
    IN p_property_id VARCHAR(30),
    IN p_repair_id INT,
    IN p_patch_json JSON
)
BEGIN
    DECLARE v_invalid_keys INT DEFAULT 0;
    DECLARE v_custodian INT;
    DECLARE v_eq_status VARCHAR(20);
    DECLARE v_exists INT DEFAULT 0;

    DECLARE v_rdate DATE;
    DECLARE v_reason TEXT;
    DECLARE v_content TEXT;
    DECLARE v_rstatus VARCHAR(20);
    DECLARE v_cdate DATE;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION, SQLSTATE '01000' BEGIN ROLLBACK; RESIGNAL; END;

    CALL `sp_require_role`(p_actor_id, '財產保管人');

    IF p_patch_json IS NULL OR JSON_TYPE(p_patch_json) <> 'OBJECT' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 修改資料必須為 JSON 物件';
    END IF;

    SELECT COUNT(*) INTO v_invalid_keys
      FROM JSON_TABLE(JSON_KEYS(p_patch_json), '$[*]' COLUMNS (`k` VARCHAR(64) PATH '$')) AS jt
     WHERE jt.`k` NOT IN ('repair_date', 'fault_reason', 'repair_content', 'repair_status', 'completion_date');
    IF v_invalid_keys > 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 包含不允許或未定義的維修修改欄位';
    END IF;

    START TRANSACTION;
    SELECT `custodian_id`, `status` INTO v_custodian, v_eq_status
      FROM `EQUIPMENT` WHERE `property_id` = p_property_id FOR UPDATE;
    IF v_custodian IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[404] 查無此財產編號之設備';
    END IF;
    IF v_custodian <> p_actor_id THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[403] 您無權存取或操作非本人保管之設備';
    END IF;
    IF v_eq_status = '報廢申請中' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[409] 此設備目前為「報廢申請中」，禁止修改維修紀錄';
    END IF;

    SELECT COUNT(*), MAX(`repair_date`), MAX(`fault_reason`), MAX(`repair_content`), MAX(`repair_status`), MAX(`completion_date`)
      INTO v_exists, v_rdate, v_reason, v_content, v_rstatus, v_cdate
      FROM `EQUIPMENT_MAINTENANCE`
     WHERE `repair_id` = p_repair_id AND `property_id` = p_property_id
       FOR UPDATE;
    IF v_exists = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[404] 查無該設備對應之維修紀錄編號';
    END IF;

    IF JSON_CONTAINS_PATH(p_patch_json, 'one', '$.repair_date') THEN
        IF JSON_TYPE(JSON_EXTRACT(p_patch_json, '$.repair_date')) = 'NULL' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 欄位 repair_date 不可設為 null';
        END IF;
        SET v_rdate = CAST(JSON_UNQUOTE(JSON_EXTRACT(p_patch_json, '$.repair_date')) AS DATE);
    END IF;

    IF JSON_CONTAINS_PATH(p_patch_json, 'one', '$.fault_reason') THEN
        IF JSON_TYPE(JSON_EXTRACT(p_patch_json, '$.fault_reason')) = 'NULL' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 欄位 fault_reason 不可設為 null';
        END IF;
        SET v_reason = TRIM(JSON_UNQUOTE(JSON_EXTRACT(p_patch_json, '$.fault_reason')));
        IF v_reason = '' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 故障原因不可為空白';
        END IF;
    END IF;

    IF JSON_CONTAINS_PATH(p_patch_json, 'one', '$.repair_content') THEN
        IF JSON_TYPE(JSON_EXTRACT(p_patch_json, '$.repair_content')) = 'NULL' THEN
            SET v_content = NULL;
        ELSE
            SET v_content = NULLIF(TRIM(JSON_UNQUOTE(JSON_EXTRACT(p_patch_json, '$.repair_content'))), '');
        END IF;
    END IF;

    IF JSON_CONTAINS_PATH(p_patch_json, 'one', '$.repair_status') THEN
        IF JSON_TYPE(JSON_EXTRACT(p_patch_json, '$.repair_status')) = 'NULL' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 欄位 repair_status 不可設為 null';
        END IF;
        SET v_rstatus = TRIM(JSON_UNQUOTE(JSON_EXTRACT(p_patch_json, '$.repair_status')));
        IF v_rstatus NOT IN ('待維修', '維修中', '已完成') THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '[422] 無效的維修狀態';
        END IF;
    END IF;

    IF JSON_CONTAINS_PATH(p_patch_json, 'one', '$.completion_date') THEN
        IF JSON_TYPE(JSON_EXTRACT(p_patch_json, '$.completion_date')) = 'NULL' THEN
            SET v_cdate = NULL;
        ELSE
            SET v_cdate = CAST(JSON_UNQUOTE(JSON_EXTRACT(p_patch_json, '$.completion_date')) AS DATE);
        END IF;
    END IF;

    UPDATE `EQUIPMENT_MAINTENANCE`
       SET `repair_date` = v_rdate,
           `fault_reason` = v_reason,
           `repair_content` = v_content,
           `repair_status` = v_rstatus,
           `completion_date` = v_cdate
     WHERE `repair_id` = p_repair_id AND `property_id` = p_property_id;

    COMMIT;

    SELECT `repair_id`, `property_id`, `repair_date`, `fault_reason`,
           `repair_content`, `repair_status`, `completion_date`
      FROM `EQUIPMENT_MAINTENANCE`
     WHERE `repair_id` = p_repair_id AND `property_id` = p_property_id;
END//

DELIMITER ;
