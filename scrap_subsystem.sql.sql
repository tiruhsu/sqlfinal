-- =====================================================================
-- 高雄大學設備管理系統 - 設備報廢子系統 (MySQL 8.4)
--
--   資料表    SCRAP_APPLICATION
--   觸發器    申請規則、審核與完成流程、保留紀錄（3 個）
--   檢視表    v_scrap_application_detail
--   預存程序  申請 1、審核 1、通知 1、完成 1、查詢 1，另附共用權限檢查
--
-- 前置條件（須先存在，屬使用者管理、設備管理子系統）：
--   USER_ACCOUNT、CUSTODIAN、EQUIPMENT_MANAGER、SCRAP_HANDLER、EQUIPMENT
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
-- 9. 報廢申請（保留申請時的財產編號與設備名稱；設備刪除後 property_id 設為 NULL）
CREATE TABLE IF NOT EXISTS `SCRAP_APPLICATION` (
    `application_id`          INT AUTO_INCREMENT PRIMARY KEY,
    `snapshot_property_id`    VARCHAR(30) NOT NULL,
    `snapshot_equipment_name` VARCHAR(100) NOT NULL,
    `application_date`        DATE NOT NULL,
    `scrap_reason`            TEXT NOT NULL,
    `review_result`           ENUM('待審核', '核可', '不核可') NOT NULL DEFAULT '待審核',
    `review_date`             DATE NULL,
    `approval_notice_date`    DATE NULL,
    `scrap_completion_date`   DATE NULL,
    `review_comment`          TEXT NULL,
    `applicant_id`            INT NOT NULL,
    `reviewer_id`             INT NULL,
    `property_id`             VARCHAR(30) NULL,
    CONSTRAINT `fk_scrap_applicant` FOREIGN KEY (`applicant_id`) REFERENCES `CUSTODIAN` (`user_id`)
        ON UPDATE CASCADE ON DELETE RESTRICT,
    CONSTRAINT `fk_scrap_reviewer` FOREIGN KEY (`reviewer_id`) REFERENCES `SCRAP_HANDLER` (`user_id`)
        ON UPDATE CASCADE ON DELETE SET NULL,
    CONSTRAINT `fk_scrap_equipment` FOREIGN KEY (`property_id`) REFERENCES `EQUIPMENT` (`property_id`)
        ON UPDATE CASCADE ON DELETE SET NULL
) ENGINE=InnoDB;


-- =====================================================================
-- 2. 觸發器
-- =====================================================================
DELIMITER //

-- ---------- 新申請：必須是待審核，同一設備只能有一筆未結束的申請 ----------
-- （組內 init.sql 已有同樣的「一筆申請」檢查，這裡保留，讓本檔不依賴它）
DROP TRIGGER IF EXISTS `trg_scrap_bi`//
CREATE TRIGGER `trg_scrap_bi` BEFORE INSERT ON `SCRAP_APPLICATION` FOR EACH ROW
BEGIN
    IF NEW.`review_result` <> '待審核' OR NEW.`review_date` IS NOT NULL
       OR NEW.`approval_notice_date` IS NOT NULL OR NEW.`scrap_completion_date` IS NOT NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '新申請必須為「待審核」，且尚無審核、通知、完成日期';
    END IF;
    IF EXISTS (SELECT 1 FROM `SCRAP_APPLICATION`
                WHERE `property_id` = NEW.`property_id`
                  AND (`review_result` = '待審核'
                       OR (`review_result` = '核可' AND `scrap_completion_date` IS NULL))) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '此設備已有尚未結束的報廢申請';
    END IF;
END//

-- ---------- 流程：待審核 → 核可 / 不核可；核可 → 通知 → 完成報廢 ----------
DROP TRIGGER IF EXISTS `trg_scrap_bu`//
CREATE TRIGGER `trg_scrap_bu` BEFORE UPDATE ON `SCRAP_APPLICATION` FOR EACH ROW
BEGIN
    IF NEW.`review_result` <> OLD.`review_result` THEN
        IF OLD.`review_result` <> '待審核' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '已審核的申請不可更改審核結果';
        END IF;
        IF NEW.`reviewer_id` IS NULL OR NEW.`review_date` IS NULL THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '審核時必須記錄審核人員與審核日期';
        END IF;
    END IF;
    IF NEW.`approval_notice_date` IS NOT NULL AND NEW.`review_result` <> '核可' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '核可的申請才能寄核准通知';
    END IF;
    IF NEW.`scrap_completion_date` IS NOT NULL
       AND (NEW.`review_result` <> '核可' OR NEW.`approval_notice_date` IS NULL) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '須核可並寄出通知後，才能完成報廢';
    END IF;
END//

-- ---------- 報廢申請紀錄一律保留 ----------
DROP TRIGGER IF EXISTS `trg_scrap_bd`//
CREATE TRIGGER `trg_scrap_bd` BEFORE DELETE ON `SCRAP_APPLICATION` FOR EACH ROW
BEGIN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '報廢申請紀錄不可刪除';
END//

DELIMITER ;


-- =====================================================================
-- 3. 檢視表
-- =====================================================================
-- 報廢申請與目前進度
CREATE OR REPLACE VIEW `v_scrap_application_detail` AS
SELECT s.`application_id`, s.`snapshot_property_id`, s.`snapshot_equipment_name`,
       s.`applicant_id`, a.`name` AS `applicant_name`,
       s.`application_date`, s.`scrap_reason`, s.`review_result`,
       s.`reviewer_id`, r.`name` AS `reviewer_name`, s.`review_date`, s.`review_comment`,
       s.`approval_notice_date`, s.`scrap_completion_date`,
       CASE WHEN s.`review_result` = '待審核' THEN '待審核'
            WHEN s.`review_result` = '不核可' THEN '不核可'
            WHEN s.`scrap_completion_date` IS NOT NULL THEN '已完成報廢'
            WHEN s.`approval_notice_date` IS NOT NULL THEN '已通知，待完成報廢'
            ELSE '已核可，待通知' END AS `progress`
  FROM `SCRAP_APPLICATION` s
  JOIN `USER_ACCOUNT` a ON a.`user_id` = s.`applicant_id`
  LEFT JOIN `USER_ACCOUNT` r ON r.`user_id` = s.`reviewer_id`;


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

-- ---------- 申請報廢（保管人，只能申請自己保管的設備） ----------
DROP PROCEDURE IF EXISTS `sp_apply_scrap`//
CREATE PROCEDURE `sp_apply_scrap`(IN p_actor_id INT, IN p_property_id VARCHAR(30),
    IN p_reason TEXT, OUT p_application_id INT)
BEGIN
    DECLARE v_name VARCHAR(100);
    DECLARE v_custodian INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION, SQLSTATE '01000' BEGIN ROLLBACK; RESIGNAL; END;
    CALL `sp_require_role`(p_actor_id, '財產保管人');
    IF TRIM(COALESCE(p_reason, '')) = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '請填寫報廢原因';
    END IF;

    START TRANSACTION;
    SELECT `equipment_name`, `custodian_id` INTO v_name, v_custodian
      FROM `EQUIPMENT` WHERE `property_id` = p_property_id FOR UPDATE;
    IF NOT (v_custodian <=> p_actor_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '查無此設備，或您不是保管人';
    END IF;

    INSERT INTO `SCRAP_APPLICATION` (`snapshot_property_id`, `snapshot_equipment_name`,
        `application_date`, `scrap_reason`, `applicant_id`, `property_id`)
    VALUES (p_property_id, v_name, CURDATE(), p_reason, p_actor_id, p_property_id);
    SET p_application_id = LAST_INSERT_ID();

    UPDATE `EQUIPMENT` SET `status` = '報廢申請中' WHERE `property_id` = p_property_id;
    COMMIT;
END//

-- ---------- 審核：p_approved = 1 核可，0 不核可（設備恢復使用中） ----------
DROP PROCEDURE IF EXISTS `sp_review_scrap`//
CREATE PROCEDURE `sp_review_scrap`(IN p_actor_id INT, IN p_application_id INT,
    IN p_approved BOOLEAN, IN p_comment TEXT)
BEGIN
    DECLARE v_result VARCHAR(10);
    DECLARE v_property VARCHAR(30);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION, SQLSTATE '01000' BEGIN ROLLBACK; RESIGNAL; END;
    CALL `sp_require_role`(p_actor_id, '報廢處理人員');
    IF p_approved IS NULL OR TRIM(COALESCE(p_comment, '')) = '' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '請指定核可與否，並填寫審核意見';
    END IF;

    START TRANSACTION;
    SELECT `review_result`, `property_id` INTO v_result, v_property
      FROM `SCRAP_APPLICATION` WHERE `application_id` = p_application_id FOR UPDATE;
    IF NOT (v_result <=> '待審核') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '查無待審核的申請';
    END IF;

    UPDATE `SCRAP_APPLICATION`
       SET `review_result` = IF(p_approved, '核可', '不核可'), `reviewer_id` = p_actor_id,
           `review_date` = CURDATE(), `review_comment` = p_comment
     WHERE `application_id` = p_application_id;
    IF NOT p_approved THEN
        UPDATE `EQUIPMENT` SET `status` = '使用中' WHERE `property_id` = v_property;
    END IF;
    COMMIT;
END//

-- ---------- 核准通知：記錄日期並回傳寄件資料（實際寄信由應用程式執行） ----------
DROP PROCEDURE IF EXISTS `sp_send_scrap_notice`//
CREATE PROCEDURE `sp_send_scrap_notice`(IN p_actor_id INT, IN p_application_id INT)
BEGIN
    CALL `sp_require_role`(p_actor_id, '報廢處理人員');
    UPDATE `SCRAP_APPLICATION` SET `approval_notice_date` = CURDATE()
     WHERE `application_id` = p_application_id
       AND `review_result` = '核可' AND `approval_notice_date` IS NULL;
    IF ROW_COUNT() = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '查無待通知的申請';
    END IF;
    SELECT s.`application_id`, u.`name` AS `applicant_name`, u.`email`,
           s.`snapshot_property_id`, s.`snapshot_equipment_name`, s.`review_comment`
      FROM `SCRAP_APPLICATION` s
      JOIN `USER_ACCOUNT` u ON u.`user_id` = s.`applicant_id`
     WHERE s.`application_id` = p_application_id;
END//

-- ---------- 完成報廢：登錄日期，刪除設備資料（申請紀錄保留） ----------
DROP PROCEDURE IF EXISTS `sp_complete_scrap`//
CREATE PROCEDURE `sp_complete_scrap`(IN p_actor_id INT, IN p_application_id INT)
BEGIN
    DECLARE v_property VARCHAR(30);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION, SQLSTATE '01000' BEGIN ROLLBACK; RESIGNAL; END;
    CALL `sp_require_role`(p_actor_id, '報廢處理人員');

    START TRANSACTION;
    SELECT `property_id` INTO v_property
      FROM `SCRAP_APPLICATION`
     WHERE `application_id` = p_application_id AND `review_result` = '核可'
       AND `approval_notice_date` IS NOT NULL AND `scrap_completion_date` IS NULL
       FOR UPDATE;
    IF v_property IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '查無可完成報廢的申請（須先核可並通知）';
    END IF;

    UPDATE `SCRAP_APPLICATION` SET `scrap_completion_date` = CURDATE()
     WHERE `application_id` = p_application_id;
    DELETE FROM `EQUIPMENT` WHERE `property_id` = v_property;
    COMMIT;
END//

-- ---------- 查詢進度（報廢處理人員看全部，其他人看自己的） ----------
DROP PROCEDURE IF EXISTS `sp_get_scrap_applications`//
CREATE PROCEDURE `sp_get_scrap_applications`(IN p_actor_id INT)
BEGIN
    DECLARE v_all BOOLEAN;
    SET v_all = EXISTS (SELECT 1 FROM `SCRAP_HANDLER` WHERE `user_id` = p_actor_id);
    SELECT * FROM `v_scrap_application_detail`
     WHERE v_all OR `applicant_id` = p_actor_id ORDER BY `application_id`;
END//

DELIMITER ;


-- =====================================================================
-- 呼叫範例（整段在註解內，不會自動執行；需要時複製出來跑）
-- 假設：使用者 1 是 P001 的保管人，使用者 3 是報廢處理人員
-- =====================================================================
/*
SET @owner = 1, @handler = 3;

CALL sp_apply_scrap(@owner, 'P001', '故障無法修復', @app);
CALL sp_review_scrap(@handler, @app, TRUE, '同意報廢');   -- FALSE = 不核可
CALL sp_send_scrap_notice(@handler, @app);                -- 回傳寄件資料
CALL sp_complete_scrap(@handler, @app);
CALL sp_get_scrap_applications(@owner);
*/
