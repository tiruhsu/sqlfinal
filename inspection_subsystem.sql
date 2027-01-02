-- =====================================================================
-- 高雄大學設備管理系統 - 設備抽查子系統 (MySQL 8.4)
--
--   資料表    INSPECTION_TASK、AUDIT_RECORD、DEFECT_ITEM
--   觸發器    查核狀態流程、缺失改善流程（6 個）
--   檢視表    v_audit_record_detail、v_defect_tracking、v_inspection_progress
--   預存程序  抽查前 3、抽查時 2、抽查後 3、查詢 1，另附共用權限檢查
--
-- 前置條件（須先存在，屬使用者管理、設備管理子系統）：
--   UNIT、USER_ACCOUNT、CUSTODIAN、EQUIPMENT_MANAGER、SCRAP_HANDLER、EQUIPMENT
--   （SCRAP_HANDLER 是共用的 sp_require_role 會讀取到）
--
-- 可重複執行，不會清除資料：資料表已存在就保留（結構也不會更新），
-- 觸發器、檢視表、子系統的預存程序則以本檔內容覆蓋。
--
-- 含交易的程序會自行 COMMIT / ROLLBACK，呼叫端不要再包一層交易。
-- p_actor_id 必須由應用程式依登入狀態帶入。
-- =====================================================================
SET NAMES utf8mb4 COLLATE utf8mb4_unicode_ci;
USE `app_db`;


-- =====================================================================
-- 1. 資料表
-- =====================================================================
-- 10. 抽查作業
CREATE TABLE IF NOT EXISTS `INSPECTION_TASK` (
    `task_id`       INT AUTO_INCREMENT PRIMARY KEY,
    `academic_year` VARCHAR(10) NOT NULL,
    `description`   TEXT NULL,
    `start_date`    DATE NOT NULL,
    `end_date`      DATE NOT NULL,
    CONSTRAINT `chk_inspection_dates` CHECK (`end_date` >= `start_date`)
) ENGINE=InnoDB;

-- 11. 查核紀錄（抽查結果為導出屬性，見 v_audit_record_detail）
CREATE TABLE IF NOT EXISTS `AUDIT_RECORD` (
    `audit_id`     INT AUTO_INCREMENT PRIMARY KEY,
    `notify_date`  DATE NULL,
    `audit_date`   DATE NULL,
    `audit_status` ENUM('已通知', '已抽查', '缺失改善中', '已結案') NOT NULL DEFAULT '已通知',
    `remarks`      TEXT NULL,
    `inspector_id` INT NULL,
    `property_id`  VARCHAR(30) NOT NULL,
    `task_id`      INT NOT NULL,
    UNIQUE KEY `uq_audit_task_property` (`task_id`, `property_id`),
    CONSTRAINT `chk_audit_date_required` CHECK (`audit_status` = '已通知' OR `audit_date` IS NOT NULL),
    CONSTRAINT `chk_audit_after_notice` CHECK (`audit_date` IS NULL
        OR (`notify_date` IS NOT NULL AND `audit_date` >= `notify_date`)),
    CONSTRAINT `fk_audit_inspector` FOREIGN KEY (`inspector_id`) REFERENCES `EQUIPMENT_MANAGER` (`user_id`)
        ON UPDATE CASCADE ON DELETE SET NULL,
    CONSTRAINT `fk_audit_equipment` FOREIGN KEY (`property_id`) REFERENCES `EQUIPMENT` (`property_id`)
        ON UPDATE CASCADE ON DELETE CASCADE,
    CONSTRAINT `fk_audit_task` FOREIGN KEY (`task_id`) REFERENCES `INSPECTION_TASK` (`task_id`)
        ON UPDATE CASCADE ON DELETE CASCADE
) ENGINE=InnoDB;

-- 12. 缺失項目（查核紀錄的弱個體）
CREATE TABLE IF NOT EXISTS `DEFECT_ITEM` (
    `audit_id`                INT NOT NULL,
    `defect_seq`              INT NOT NULL,
    `defect_type`             ENUM('標籤缺漏', '位置不符', '保管人不符', '設備毀損', '其他') NOT NULL,
    `defect_description`      TEXT NOT NULL,
    `improvement_deadline`    DATE NOT NULL,
    `improvement_description` TEXT NULL,
    `improvement_date`        DATE NULL,
    `improvement_status`      ENUM('待改善', '已回報待複查', '改善完成', '退回重改') NOT NULL DEFAULT '待改善',
    `recheck_date`            DATE NULL,
    `recheck_comment`         TEXT NULL,
    `reporter_id`             INT NULL,
    PRIMARY KEY (`audit_id`, `defect_seq`),
    KEY `idx_defect_status_deadline` (`improvement_status`, `improvement_deadline`),
    CONSTRAINT `chk_defect_report` CHECK (
        (`improvement_status` = '待改善' AND `improvement_date` IS NULL)
        OR (`improvement_status` <> '待改善' AND `improvement_date` IS NOT NULL
            AND `improvement_description` IS NOT NULL)),
    CONSTRAINT `chk_defect_recheck` CHECK (
        (`improvement_status` IN ('改善完成', '退回重改')) = (`recheck_date` IS NOT NULL)),
    CONSTRAINT `chk_defect_recheck_date` CHECK (`recheck_date` IS NULL OR `recheck_date` >= `improvement_date`),
    CONSTRAINT `fk_defect_audit` FOREIGN KEY (`audit_id`) REFERENCES `AUDIT_RECORD` (`audit_id`)
        ON UPDATE CASCADE ON DELETE CASCADE,
    CONSTRAINT `fk_defect_reporter` FOREIGN KEY (`reporter_id`) REFERENCES `CUSTODIAN` (`user_id`)
        ON UPDATE CASCADE ON DELETE SET NULL
) ENGINE=InnoDB;


-- =====================================================================
-- 2. 觸發器
-- =====================================================================
DELIMITER //


-- ---------- 查核紀錄：已通知 → 已抽查 → 缺失改善中 → 已結案 ----------
DROP TRIGGER IF EXISTS `trg_audit_bi`//
CREATE TRIGGER `trg_audit_bi` BEFORE INSERT ON `AUDIT_RECORD` FOR EACH ROW
BEGIN
    IF NEW.`audit_status` <> '已通知' OR NEW.`audit_date` IS NOT NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '新查核紀錄的狀態必須為「已通知」且尚無抽查日期';
    END IF;
END//

DROP TRIGGER IF EXISTS `trg_audit_bu`//
CREATE TRIGGER `trg_audit_bu` BEFORE UPDATE ON `AUDIT_RECORD` FOR EACH ROW
BEGIN
    DECLARE v_total INT;
    DECLARE v_unfinished INT;
    DECLARE v_start DATE;
    DECLARE v_end DATE;

    IF NEW.`audit_status` <> OLD.`audit_status` THEN
        IF NOT ((OLD.`audit_status` = '已通知' AND NEW.`audit_status` = '已抽查')
             OR (OLD.`audit_status` = '已抽查' AND NEW.`audit_status` IN ('缺失改善中', '已結案'))
             OR (OLD.`audit_status` = '缺失改善中' AND NEW.`audit_status` = '已結案')) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '查核狀態只能依序前進：已通知、已抽查、缺失改善中、已結案';
        END IF;

        SELECT COUNT(*), COALESCE(SUM(`improvement_status` <> '改善完成'), 0)
          INTO v_total, v_unfinished
          FROM `DEFECT_ITEM` WHERE `audit_id` = OLD.`audit_id`;
        IF NEW.`audit_status` = '缺失改善中' AND v_total = 0 THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '沒有缺失項目，不可進入缺失改善';
        END IF;
        IF NEW.`audit_status` = '已結案' AND v_unfinished > 0 THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '尚有缺失未改善完成，不可結案';
        END IF;
    END IF;

    IF NEW.`audit_date` IS NOT NULL AND NOT (NEW.`audit_date` <=> OLD.`audit_date`) THEN
        IF NEW.`inspector_id` IS NULL THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '登錄抽查日期時必須記錄抽查人員';
        END IF;
        SELECT `start_date`, `end_date` INTO v_start, v_end
          FROM `INSPECTION_TASK` WHERE `task_id` = NEW.`task_id`;
        IF NEW.`audit_date` NOT BETWEEN v_start AND v_end OR NEW.`audit_date` > CURDATE() THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '抽查日期須在抽查作業起迄日內，且不可晚於今天';
        END IF;
    END IF;
END//

-- ---------- 缺失項目：待改善 → 已回報待複查 → 改善完成 / 退回重改 ----------
DROP TRIGGER IF EXISTS `trg_defect_bi`//
CREATE TRIGGER `trg_defect_bi` BEFORE INSERT ON `DEFECT_ITEM` FOR EACH ROW
BEGIN
    DECLARE v_status VARCHAR(10);
    DECLARE v_audit_date DATE;
    DECLARE v_seq INT;

    SELECT `audit_status`, `audit_date` INTO v_status, v_audit_date
      FROM `AUDIT_RECORD` WHERE `audit_id` = NEW.`audit_id` FOR UPDATE;

    IF v_status NOT IN ('已抽查', '缺失改善中') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '僅「已抽查」或「缺失改善中」的查核紀錄可登錄缺失';
    END IF;
    IF NEW.`improvement_status` <> '待改善' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '新缺失項目的改善狀態必須為「待改善」';
    END IF;
    IF NEW.`improvement_deadline` < v_audit_date THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '改善期限不可早於抽查日期';
    END IF;

    -- defect_seq 傳入 0 時自動編號（同一查核紀錄內遞增）
    IF NEW.`defect_seq` <= 0 THEN
        SELECT COALESCE(MAX(`defect_seq`), 0) + 1 INTO v_seq
          FROM `DEFECT_ITEM` WHERE `audit_id` = NEW.`audit_id` FOR SHARE;
        -- 本表觸發器內不可用 FOR UPDATE（error 1442）；查核紀錄列已上鎖，足以排序並行寫入
        SET NEW.`defect_seq` = v_seq;
    END IF;
END//

DROP TRIGGER IF EXISTS `trg_defect_ai`//
CREATE TRIGGER `trg_defect_ai` AFTER INSERT ON `DEFECT_ITEM` FOR EACH ROW
BEGIN
    UPDATE `AUDIT_RECORD` SET `audit_status` = '缺失改善中'
     WHERE `audit_id` = NEW.`audit_id` AND `audit_status` = '已抽查';
END//

DROP TRIGGER IF EXISTS `trg_defect_bu`//
CREATE TRIGGER `trg_defect_bu` BEFORE UPDATE ON `DEFECT_ITEM` FOR EACH ROW
BEGIN
    DECLARE v_custodian INT;

    IF OLD.`improvement_status` = '改善完成' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '已改善完成的缺失不可再修改';
    END IF;

    IF NEW.`improvement_status` <> OLD.`improvement_status` THEN
        IF NOT ((OLD.`improvement_status` IN ('待改善', '退回重改') AND NEW.`improvement_status` = '已回報待複查')
             OR (OLD.`improvement_status` = '已回報待複查' AND NEW.`improvement_status` IN ('改善完成', '退回重改'))) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '改善狀態流程錯誤（需先回報，再複查）';
        END IF;

        IF NEW.`improvement_status` = '已回報待複查' THEN
            SELECT e.`custodian_id` INTO v_custodian
              FROM `AUDIT_RECORD` a JOIN `EQUIPMENT` e ON e.`property_id` = a.`property_id`
             WHERE a.`audit_id` = OLD.`audit_id`;
            IF NOT (NEW.`reporter_id` <=> v_custodian) THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '僅該設備的保管人可填報改善情形';
            END IF;
            SET NEW.`recheck_date` = NULL, NEW.`recheck_comment` = NULL;
        END IF;
    END IF;
END//

DROP TRIGGER IF EXISTS `trg_defect_bd`//
CREATE TRIGGER `trg_defect_bd` BEFORE DELETE ON `DEFECT_ITEM` FOR EACH ROW
BEGIN
    IF EXISTS (SELECT 1 FROM `AUDIT_RECORD`
                WHERE `audit_id` = OLD.`audit_id` AND `audit_status` = '已結案') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '已結案查核的缺失項目不可刪除';
    END IF;
END//

DELIMITER ;


-- =====================================================================
-- 3. 檢視表
-- =====================================================================
-- 查核紀錄（含導出屬性：抽查結果）
CREATE OR REPLACE VIEW `v_audit_record_detail` AS
SELECT a.`audit_id`, a.`task_id`, t.`academic_year`, a.`property_id`, e.`equipment_name`,
       e.`custodian_id`, c.`name` AS `custodian_name`,
       a.`notify_date`, a.`audit_date`, a.`audit_status`, a.`remarks`,
       a.`inspector_id`, i.`name` AS `inspector_name`,
       COUNT(d.`defect_seq`) AS `defect_count`,
       COALESCE(SUM(d.`improvement_status` <> '改善完成'), 0) AS `unfinished_defect_count`,
       CASE WHEN a.`audit_date` IS NULL THEN NULL
            WHEN COUNT(d.`defect_seq`) = 0 THEN '無缺失'
            ELSE '有缺失' END AS `audit_result`
  FROM `AUDIT_RECORD` a
  JOIN `INSPECTION_TASK` t ON t.`task_id` = a.`task_id`
  JOIN `EQUIPMENT` e ON e.`property_id` = a.`property_id`
  JOIN `USER_ACCOUNT` c ON c.`user_id` = e.`custodian_id`
  LEFT JOIN `USER_ACCOUNT` i ON i.`user_id` = a.`inspector_id`
  LEFT JOIN `DEFECT_ITEM` d ON d.`audit_id` = a.`audit_id`
 GROUP BY a.`audit_id`, t.`academic_year`, e.`equipment_name`, e.`custodian_id`, c.`name`, i.`name`;

-- 缺失改善追蹤（含逾期天數）
CREATE OR REPLACE VIEW `v_defect_tracking` AS
SELECT d.`audit_id`, d.`defect_seq`, a.`task_id`, a.`property_id`, e.`equipment_name`,
       e.`custodian_id`, u.`name` AS `custodian_name`,
       d.`defect_type`, d.`defect_description`, d.`improvement_deadline`,
       d.`improvement_status`, d.`improvement_description`, d.`improvement_date`,
       d.`recheck_date`, d.`recheck_comment`,
       IF(d.`improvement_status` IN ('待改善', '退回重改') AND d.`improvement_deadline` < CURDATE(),
          DATEDIFF(CURDATE(), d.`improvement_deadline`), 0) AS `overdue_days`
  FROM `DEFECT_ITEM` d
  JOIN `AUDIT_RECORD` a ON a.`audit_id` = d.`audit_id`
  JOIN `EQUIPMENT` e ON e.`property_id` = a.`property_id`
  JOIN `USER_ACCOUNT` u ON u.`user_id` = e.`custodian_id`;

-- 各次抽查作業進度
CREATE OR REPLACE VIEW `v_inspection_progress` AS
SELECT t.`task_id`, t.`academic_year`, t.`start_date`, t.`end_date`,
       COUNT(a.`audit_id`) AS `total_count`,
       COUNT(a.`notify_date`) AS `notified_count`,
       COUNT(a.`audit_date`) AS `audited_count`,
       COALESCE(SUM(a.`audit_status` = '缺失改善中'), 0) AS `improving_count`,
       COALESCE(SUM(a.`audit_status` = '已結案'), 0) AS `closed_count`
  FROM `INSPECTION_TASK` t
  LEFT JOIN `AUDIT_RECORD` a ON a.`task_id` = t.`task_id`
 GROUP BY t.`task_id`;


-- =====================================================================
-- 4. 預存程序
-- =====================================================================
DELIMITER //


-- ---------- 共用：角色檢查（其他子系統也使用） ----------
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
        SET v_msg = CONCAT('權限不足：需要「', p_role, '」角色');
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;
    END IF;
END//

-- ---------- 抽查前：建立作業、挑選設備、寄出通知 ----------
DROP PROCEDURE IF EXISTS `sp_create_inspection_task`//
CREATE PROCEDURE `sp_create_inspection_task`(IN p_actor_id INT, IN p_academic_year VARCHAR(10),
    IN p_description TEXT, IN p_start DATE, IN p_end DATE, OUT p_task_id INT)
BEGIN
    CALL `sp_require_role`(p_actor_id, '設備管理人員');
    INSERT INTO `INSPECTION_TASK` (`academic_year`, `description`, `start_date`, `end_date`)
    VALUES (p_academic_year, p_description, p_start, p_end);
    SET p_task_id = LAST_INSERT_ID();
END//

DROP PROCEDURE IF EXISTS `sp_add_audit_targets`//
-- 挑選受抽查設備，p_property_ids 例：["P001","P002"]
CREATE PROCEDURE `sp_add_audit_targets`(IN p_actor_id INT, IN p_task_id INT, IN p_property_ids JSON)
BEGIN
    CALL `sp_require_role`(p_actor_id, '設備管理人員');
    INSERT INTO `AUDIT_RECORD` (`property_id`, `task_id`)
    SELECT jt.`pid`, p_task_id
      FROM JSON_TABLE(p_property_ids, '$[*]'
               COLUMNS (`pid` VARCHAR(30) PATH '$' ERROR ON ERROR)) AS jt;
END//

DROP PROCEDURE IF EXISTS `sp_send_audit_notices`//
-- 記錄通知日期，並回傳寄件清單（實際寄信由應用程式執行）
CREATE PROCEDURE `sp_send_audit_notices`(IN p_actor_id INT, IN p_task_id INT)
BEGIN
    DECLARE EXIT HANDLER FOR SQLEXCEPTION, SQLSTATE '01000' BEGIN ROLLBACK; RESIGNAL; END;
    CALL `sp_require_role`(p_actor_id, '設備管理人員');
    START TRANSACTION;
    SELECT a.`audit_id`, u.`name` AS `custodian_name`, u.`email`, e.`property_id`,
           e.`equipment_name`, e.`location`, t.`start_date`, t.`end_date`
      FROM `AUDIT_RECORD` a
      JOIN `INSPECTION_TASK` t ON t.`task_id` = a.`task_id`
      JOIN `EQUIPMENT` e ON e.`property_id` = a.`property_id`
      JOIN `USER_ACCOUNT` u ON u.`user_id` = e.`custodian_id`
     WHERE a.`task_id` = p_task_id AND a.`notify_date` IS NULL
       FOR UPDATE OF a;
    UPDATE `AUDIT_RECORD` SET `notify_date` = CURDATE()
     WHERE `task_id` = p_task_id AND `notify_date` IS NULL;
    COMMIT;
END//

-- ---------- 抽查時：登錄抽查結果與缺失 ----------
DROP PROCEDURE IF EXISTS `sp_record_audit_result`//
-- 登錄抽查結果。p_defects 傳 NULL 或 [] 表示無缺失（直接結案），否則例如：
-- [{"type":"標籤缺漏","description":"財產標籤脫落","deadline":"2026-10-31"}]
CREATE PROCEDURE `sp_record_audit_result`(IN p_actor_id INT, IN p_audit_id INT,
    IN p_audit_date DATE, IN p_defects JSON, IN p_remarks TEXT)
BEGIN
    DECLARE v_status VARCHAR(10);
    DECLARE v_notify DATE;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION, SQLSTATE '01000' BEGIN ROLLBACK; RESIGNAL; END;
    CALL `sp_require_role`(p_actor_id, '設備管理人員');
    IF p_defects IS NOT NULL AND JSON_TYPE(p_defects) <> 'ARRAY' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '缺失清單必須是 JSON 陣列';
    END IF;

    START TRANSACTION;
    SELECT `audit_status`, `notify_date` INTO v_status, v_notify
      FROM `AUDIT_RECORD` WHERE `audit_id` = p_audit_id FOR UPDATE;
    IF v_status IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '查無此查核紀錄';
    ELSEIF v_status <> '已通知' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '此查核紀錄已登錄過抽查結果';
    ELSEIF v_notify IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '尚未寄出抽查通知';
    END IF;

    UPDATE `AUDIT_RECORD`
       SET `audit_date` = p_audit_date, `inspector_id` = p_actor_id,
           `remarks` = p_remarks, `audit_status` = '已抽查'
     WHERE `audit_id` = p_audit_id;

    IF COALESCE(JSON_LENGTH(p_defects), 0) = 0 THEN
        UPDATE `AUDIT_RECORD` SET `audit_status` = '已結案' WHERE `audit_id` = p_audit_id;
    ELSE
        INSERT INTO `DEFECT_ITEM`
            (`audit_id`, `defect_seq`, `defect_type`, `defect_description`, `improvement_deadline`)
        SELECT p_audit_id, 0, jt.`dtype`, jt.`ddesc`, jt.`deadline`
          FROM JSON_TABLE(p_defects, '$[*]' COLUMNS (
                   `dtype`    VARCHAR(20)   PATH '$.type'        ERROR ON EMPTY ERROR ON ERROR,
                   `ddesc`    VARCHAR(1000) PATH '$.description' ERROR ON EMPTY ERROR ON ERROR,
                   `deadline` DATE          PATH '$.deadline'    ERROR ON EMPTY ERROR ON ERROR)) AS jt;
    END IF;
    COMMIT;
END//

DROP PROCEDURE IF EXISTS `sp_add_defect`//
-- 補登缺失（查核紀錄尚未結案時）
CREATE PROCEDURE `sp_add_defect`(IN p_actor_id INT, IN p_audit_id INT, IN p_type VARCHAR(20),
    IN p_description TEXT, IN p_deadline DATE)
BEGIN
    CALL `sp_require_role`(p_actor_id, '設備管理人員');
    INSERT INTO `DEFECT_ITEM`
        (`audit_id`, `defect_seq`, `defect_type`, `defect_description`, `improvement_deadline`)
    VALUES (p_audit_id, 0, p_type, p_description, p_deadline);
END//

-- ---------- 抽查後：回報改善、複查、結案 ----------
DROP PROCEDURE IF EXISTS `sp_report_improvement`//
-- 保管人填報改善情形
CREATE PROCEDURE `sp_report_improvement`(IN p_actor_id INT, IN p_audit_id INT,
    IN p_defect_seq INT, IN p_description TEXT)
BEGIN
    IF TRIM(COALESCE(p_description, '')) = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '請填寫改善說明';
    END IF;
    UPDATE `DEFECT_ITEM`
       SET `improvement_description` = p_description, `improvement_date` = CURDATE(),
           `improvement_status` = '已回報待複查', `reporter_id` = p_actor_id
     WHERE `audit_id` = p_audit_id AND `defect_seq` = p_defect_seq
       AND `improvement_status` IN ('待改善', '退回重改');
    IF ROW_COUNT() = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '查無可回報的缺失項目';
    END IF;
END//

DROP PROCEDURE IF EXISTS `sp_recheck_defect`//
-- 管理人員複查：p_passed = 1 改善完成，0 退回重改（需填意見）
CREATE PROCEDURE `sp_recheck_defect`(IN p_actor_id INT, IN p_audit_id INT,
    IN p_defect_seq INT, IN p_passed BOOLEAN, IN p_comment TEXT)
BEGIN
    CALL `sp_require_role`(p_actor_id, '設備管理人員');
    IF p_passed IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '請指定複查通過或退回';
    END IF;
    IF NOT p_passed AND TRIM(COALESCE(p_comment, '')) = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '退回重改時必須填寫複查意見';
    END IF;
    UPDATE `DEFECT_ITEM`
       SET `improvement_status` = IF(p_passed, '改善完成', '退回重改'),
           `recheck_date` = CURDATE(), `recheck_comment` = p_comment
     WHERE `audit_id` = p_audit_id AND `defect_seq` = p_defect_seq
       AND `improvement_status` = '已回報待複查';
    IF ROW_COUNT() = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '查無待複查的缺失項目';
    END IF;
END//

DROP PROCEDURE IF EXISTS `sp_close_audit`//
-- 所有缺失改善完成後結案（由 trg_audit_bu 檢查）
CREATE PROCEDURE `sp_close_audit`(IN p_actor_id INT, IN p_audit_id INT)
BEGIN
    CALL `sp_require_role`(p_actor_id, '設備管理人員');
    UPDATE `AUDIT_RECORD` SET `audit_status` = '已結案'
     WHERE `audit_id` = p_audit_id AND `audit_status` IN ('已抽查', '缺失改善中');
    IF ROW_COUNT() = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '查無可結案的查核紀錄';
    END IF;
END//

-- ---------- 查詢抽查結果 ----------
DROP PROCEDURE IF EXISTS `sp_get_audit_results`//
-- 回傳兩個結果集：查核紀錄、缺失項目（管理人員看全部，其他人看自己的）
CREATE PROCEDURE `sp_get_audit_results`(IN p_actor_id INT)
BEGIN
    DECLARE v_all BOOLEAN;
    SET v_all = EXISTS (SELECT 1 FROM `EQUIPMENT_MANAGER` WHERE `user_id` = p_actor_id);
    SELECT * FROM `v_audit_record_detail`
     WHERE v_all OR `custodian_id` = p_actor_id ORDER BY `audit_id`;
    SELECT * FROM `v_defect_tracking`
     WHERE v_all OR `custodian_id` = p_actor_id ORDER BY `audit_id`, `defect_seq`;
END//

DELIMITER ;


-- =====================================================================
-- 呼叫範例（整段在註解內，不會自動執行；需要時複製出來跑）
-- 假設：使用者 1 是設備管理人員，使用者 2 是 P001、P002 的保管人
-- =====================================================================
/*
SET @admin = 1, @owner = 2;

-- 抽查前
CALL sp_create_inspection_task(@admin, '115', '第 1 次抽查',
    CURDATE(), DATE_ADD(CURDATE(), INTERVAL 30 DAY), @task);
CALL sp_add_audit_targets(@admin, @task, '["P001", "P002"]');
CALL sp_send_audit_notices(@admin, @task);                 -- 回傳寄件清單
SET @audit1 = (SELECT audit_id FROM AUDIT_RECORD WHERE task_id = @task AND property_id = 'P001');
SET @audit2 = (SELECT audit_id FROM AUDIT_RECORD WHERE task_id = @task AND property_id = 'P002');

-- 抽查時：P001 無缺失（直接結案）；P002 有一項缺失
CALL sp_record_audit_result(@admin, @audit1, CURDATE(), NULL, '帳物相符');
CALL sp_record_audit_result(@admin, @audit2, CURDATE(), JSON_ARRAY(JSON_OBJECT(
    'type', '標籤缺漏', 'description', '財產標籤脫落',
    'deadline', DATE_ADD(CURDATE(), INTERVAL 14 DAY))), NULL);

-- 抽查後
CALL sp_report_improvement(@owner, @audit2, 1, '已重新黏貼標籤');
CALL sp_recheck_defect(@admin, @audit2, 1, TRUE, '確認無誤');   -- FALSE = 退回重改
CALL sp_close_audit(@admin, @audit2);
CALL sp_get_audit_results(@owner);
*/
