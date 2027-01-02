-- 高雄大學設備管理系統 - 實體資料庫建置腳本 (MySQL 8.4)
-- 依據「六. 關聯式綱要設計」與「五. EER 綱要設計」建立

CREATE DATABASE IF NOT EXISTS `app_db`
    DEFAULT CHARACTER SET utf8mb4
    DEFAULT COLLATE utf8mb4_unicode_ci;

ALTER DATABASE `app_db`
    CHARACTER SET utf8mb4
    COLLATE utf8mb4_unicode_ci;

USE `app_db`;

-- 依相依性反向刪除既有資料表（方便重複執行）
DROP TABLE IF EXISTS `DEFECT_ITEM`;
DROP TABLE IF EXISTS `AUDIT_RECORD`;
DROP TABLE IF EXISTS `INSPECTION_TASK`;
DROP TABLE IF EXISTS `SCRAP_APPLICATION`;
DROP TABLE IF EXISTS `EQUIPMENT_MAINTENANCE`;
DROP TABLE IF EXISTS `EQUIPMENT_CHANGE_LOG`;
DROP TABLE IF EXISTS `EQUIPMENT`;
DROP TABLE IF EXISTS `ANNOUNCEMENT`;
DROP TABLE IF EXISTS `AUTH_TOKEN`;
DROP TABLE IF EXISTS `SCRAP_HANDLER`;
DROP TABLE IF EXISTS `EQUIPMENT_MANAGER`;
DROP TABLE IF EXISTS `CUSTODIAN`;
DROP TABLE IF EXISTS `USER_ACCOUNT`;
DROP TABLE IF EXISTS `UNIT`;

-- 1. 單位 (UNIT)
CREATE TABLE `UNIT` (
    `unit_id` INT AUTO_INCREMENT PRIMARY KEY,
    `unit_name` VARCHAR(50) NOT NULL,
    `unit_type` ENUM('行政單位', '教學單位', '研究單位') NOT NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 2. 使用者 (USER_ACCOUNT)
CREATE TABLE `USER_ACCOUNT` (
    `user_id` INT AUTO_INCREMENT PRIMARY KEY,
    `job_title` VARCHAR(30) NULL,
    `name` VARCHAR(30) NOT NULL,
    `phone` VARCHAR(20) NULL,
    `email` VARCHAR(100) NULL,
    `account` VARCHAR(50) NOT NULL UNIQUE,
    `password_hash` VARCHAR(255) NOT NULL,
    `unit_id` INT NOT NULL,
    `is_active` TINYINT(1) NOT NULL DEFAULT 1,
    CONSTRAINT `fk_user_unit`
        FOREIGN KEY (`unit_id`) REFERENCES `UNIT` (`unit_id`)
        ON UPDATE CASCADE
        ON DELETE RESTRICT
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 2b. 登入憑證 (AUTH_TOKEN) - 僅存 SHA-256 雜湊值，不存明文 Token
CREATE TABLE `AUTH_TOKEN` (
    `token_hash` CHAR(64) PRIMARY KEY,
    `user_id` INT NOT NULL,
    `created_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `expires_at` DATETIME NOT NULL,
    KEY `idx_auth_token_user` (`user_id`),
    CONSTRAINT `fk_auth_token_user`
        FOREIGN KEY (`user_id`) REFERENCES `USER_ACCOUNT` (`user_id`)
        ON UPDATE CASCADE
        ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 3. 財產保管人 (CUSTODIAN) - 使用者子類別（重疊且完全特殊化）
CREATE TABLE `CUSTODIAN` (
    `user_id` INT PRIMARY KEY,
    `person_type` ENUM('教師', '職員') NOT NULL,
    CONSTRAINT `fk_custodian_user`
        FOREIGN KEY (`user_id`) REFERENCES `USER_ACCOUNT` (`user_id`)
        ON UPDATE CASCADE
        ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 4. 設備管理人員 (EQUIPMENT_MANAGER) - 使用者子類別
CREATE TABLE `EQUIPMENT_MANAGER` (
    `user_id` INT PRIMARY KEY,
    `office_ext` VARCHAR(20) NOT NULL,
    `permission` VARCHAR(50) NOT NULL DEFAULT '設備抽查',
    CONSTRAINT `fk_eq_manager_user`
        FOREIGN KEY (`user_id`) REFERENCES `USER_ACCOUNT` (`user_id`)
        ON UPDATE CASCADE
        ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 5. 報廢處理人員 (SCRAP_HANDLER) - 使用者子類別
CREATE TABLE `SCRAP_HANDLER` (
    `user_id` INT PRIMARY KEY,
    `office_ext` VARCHAR(20) NOT NULL,
    `permission` VARCHAR(50) NOT NULL DEFAULT '設備報廢',
    CONSTRAINT `fk_scrap_handler_user`
        FOREIGN KEY (`user_id`) REFERENCES `USER_ACCOUNT` (`user_id`)
        ON UPDATE CASCADE
        ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 6. 設備 (EQUIPMENT)
-- 註：屆齡日期為導出屬性（購入日期 + 使用年限），不另行儲存
CREATE TABLE `EQUIPMENT` (
    `property_id` VARCHAR(30) PRIMARY KEY,
    `equipment_name` VARCHAR(100) NOT NULL,
    `spec_model` VARCHAR(100) NULL,
    `purchase_date` DATE NOT NULL,
    `useful_life_years` INT NOT NULL,
    `purchase_amount` DECIMAL(12, 2) NOT NULL,
    `funding_source` VARCHAR(50) NOT NULL,
    `location` VARCHAR(100) NOT NULL,
    `status` ENUM('使用中', '報廢申請中') NOT NULL DEFAULT '使用中',
    `custodian_id` INT NOT NULL,
    `unit_id` INT NOT NULL,
    CONSTRAINT `chk_useful_life_positive` CHECK (`useful_life_years` > 0),
    CONSTRAINT `chk_purchase_amount_non_negative` CHECK (`purchase_amount` >= 0),
    CONSTRAINT `fk_equipment_custodian`
        FOREIGN KEY (`custodian_id`) REFERENCES `CUSTODIAN` (`user_id`)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT `fk_equipment_unit`
        FOREIGN KEY (`unit_id`) REFERENCES `UNIT` (`unit_id`)
        ON UPDATE CASCADE
        ON DELETE RESTRICT
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 7. 設備異動紀錄 (EQUIPMENT_CHANGE_LOG) - 設備的弱個體
CREATE TABLE `EQUIPMENT_CHANGE_LOG` (
    `property_id` VARCHAR(30) NOT NULL,
    `change_seq` INT NOT NULL,
    `change_date` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `change_type` ENUM('存放位置變更', '保管人變更', '其他資料修正') NOT NULL,
    `before_value` TEXT NULL,
    `after_value` TEXT NULL,
    PRIMARY KEY (`property_id`, `change_seq`),
    CONSTRAINT `fk_changelog_equipment`
        FOREIGN KEY (`property_id`) REFERENCES `EQUIPMENT` (`property_id`)
        ON UPDATE CASCADE
        ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 8. 設備維修紀錄 (EQUIPMENT_MAINTENANCE)
CREATE TABLE `EQUIPMENT_MAINTENANCE` (
    `repair_id` INT AUTO_INCREMENT PRIMARY KEY,
    `property_id` VARCHAR(30) NOT NULL,
    `repair_date` DATE NOT NULL,
    `fault_reason` TEXT NOT NULL,
    `repair_content` TEXT NULL,
    `repair_status` ENUM('待維修', '維修中', '已完成') NOT NULL DEFAULT '待維修',
    `completion_date` DATE NULL,
    CONSTRAINT `fk_maintenance_equipment`
        FOREIGN KEY (`property_id`) REFERENCES `EQUIPMENT` (`property_id`)
        ON UPDATE CASCADE
        ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 9. 報廢申請 (SCRAP_APPLICATION)
-- 註：保留申請時財產編號與設備名稱快照；設備完成報廢刪除時 property_id 設為 NULL
CREATE TABLE `SCRAP_APPLICATION` (
    `application_id` INT AUTO_INCREMENT PRIMARY KEY,
    `snapshot_property_id` VARCHAR(30) NOT NULL,
    `snapshot_equipment_name` VARCHAR(100) NOT NULL,
    `application_date` DATE NOT NULL,
    `scrap_reason` TEXT NOT NULL,
    `review_result` ENUM('待審核', '核可', '不核可') NOT NULL DEFAULT '待審核',
    `review_date` DATE NULL,
    `approval_notice_date` DATE NULL,
    `scrap_completion_date` DATE NULL,
    `review_comment` TEXT NULL,
    `applicant_id` INT NOT NULL,
    `reviewer_id` INT NULL,
    `property_id` VARCHAR(30) NULL,
    CONSTRAINT `fk_scrap_applicant`
        FOREIGN KEY (`applicant_id`) REFERENCES `CUSTODIAN` (`user_id`)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT `fk_scrap_reviewer`
        FOREIGN KEY (`reviewer_id`) REFERENCES `SCRAP_HANDLER` (`user_id`)
        ON UPDATE CASCADE
        ON DELETE SET NULL,
    CONSTRAINT `fk_scrap_equipment`
        FOREIGN KEY (`property_id`) REFERENCES `EQUIPMENT` (`property_id`)
        ON UPDATE CASCADE
        ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 10. 抽查作業 (INSPECTION_TASK)
CREATE TABLE `INSPECTION_TASK` (
    `task_id` INT AUTO_INCREMENT PRIMARY KEY,
    `academic_year` VARCHAR(10) NOT NULL,
    `description` TEXT NULL,
    `start_date` DATE NOT NULL,
    `end_date` DATE NOT NULL,
    CONSTRAINT `chk_inspection_dates` CHECK (`end_date` >= `start_date`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 11. 查核紀錄 (AUDIT_RECORD)
-- 註：抽查結果（無缺失、有缺失）為導出屬性，由是否存在 DEFECT_ITEM 決定
CREATE TABLE `AUDIT_RECORD` (
    `audit_id` INT AUTO_INCREMENT PRIMARY KEY,
    `notify_date` DATE NULL,
    `audit_date` DATE NULL,
    `audit_status` ENUM('已通知', '已抽查', '缺失改善中', '已結案') NOT NULL DEFAULT '已通知',
    `remarks` TEXT NULL,
    `inspector_id` INT NULL,
    `property_id` VARCHAR(30) NOT NULL,
    `task_id` INT NOT NULL,
    UNIQUE KEY `uq_audit_task_property` (`task_id`, `property_id`),
    CONSTRAINT `fk_audit_inspector`
        FOREIGN KEY (`inspector_id`) REFERENCES `EQUIPMENT_MANAGER` (`user_id`)
        ON UPDATE CASCADE
        ON DELETE SET NULL,
    CONSTRAINT `fk_audit_equipment`
        FOREIGN KEY (`property_id`) REFERENCES `EQUIPMENT` (`property_id`)
        ON UPDATE CASCADE
        ON DELETE CASCADE,
    CONSTRAINT `fk_audit_task`
        FOREIGN KEY (`task_id`) REFERENCES `INSPECTION_TASK` (`task_id`)
        ON UPDATE CASCADE
        ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 12. 缺失項目 (DEFECT_ITEM) - 查核紀錄的弱個體
CREATE TABLE `DEFECT_ITEM` (
    `audit_id` INT NOT NULL,
    `defect_seq` INT NOT NULL,
    `defect_type` ENUM('標籤缺漏', '位置不符', '保管人不符', '設備毀損', '其他') NOT NULL,
    `defect_description` TEXT NOT NULL,
    `improvement_deadline` DATE NOT NULL,
    `improvement_description` TEXT NULL,
    `improvement_date` DATE NULL,
    `improvement_status` ENUM('待改善', '已回報待複查', '改善完成', '退回重改') NOT NULL DEFAULT '待改善',
    `recheck_date` DATE NULL,
    `recheck_comment` TEXT NULL,
    `reporter_id` INT NULL,
    PRIMARY KEY (`audit_id`, `defect_seq`),
    CONSTRAINT `fk_defect_audit`
        FOREIGN KEY (`audit_id`) REFERENCES `AUDIT_RECORD` (`audit_id`)
        ON UPDATE CASCADE
        ON DELETE CASCADE,
    CONSTRAINT `fk_defect_reporter`
        FOREIGN KEY (`reporter_id`) REFERENCES `CUSTODIAN` (`user_id`)
        ON UPDATE CASCADE
        ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 13. 公告 (ANNOUNCEMENT)
CREATE TABLE `ANNOUNCEMENT` (
    `announcement_id` INT AUTO_INCREMENT PRIMARY KEY,
    `announcement_type` ENUM('抽查時程', '報廢庫房開放', '其他重要事項') NOT NULL,
    `title` VARCHAR(200) NOT NULL,
    `content` TEXT NOT NULL,
    `publish_date` DATE NOT NULL,
    `effective_date` DATE NOT NULL,
    `expiry_date` DATE NOT NULL,
    `publisher_id` INT NOT NULL,
    CONSTRAINT `chk_announcement_dates` CHECK (`expiry_date` >= `effective_date`),
    CONSTRAINT `fk_announcement_publisher`
        FOREIGN KEY (`publisher_id`) REFERENCES `USER_ACCOUNT` (`user_id`)
        ON UPDATE CASCADE
        ON DELETE RESTRICT
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- 業務規則：同一設備同時至多只能有一筆未結案（待審核，或已核可但未完成報廢）的報廢申請
DELIMITER //

CREATE TRIGGER `trg_scrap_single_active_insert`
BEFORE INSERT ON `SCRAP_APPLICATION`
FOR EACH ROW
BEGIN
    IF NEW.`property_id` IS NOT NULL
       AND (NEW.`review_result` = '待審核'
            OR (NEW.`review_result` = '核可' AND NEW.`scrap_completion_date` IS NULL)) THEN
        IF EXISTS (
            SELECT 1 FROM `SCRAP_APPLICATION`
            WHERE `property_id` = NEW.`property_id`
              AND (`review_result` = '待審核'
                   OR (`review_result` = '核可' AND `scrap_completion_date` IS NULL))
        ) THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = '同一設備同時至多只能有一筆未結案的報廢申請';
        END IF;
    END IF;
END //

CREATE TRIGGER `trg_scrap_single_active_update`
BEFORE UPDATE ON `SCRAP_APPLICATION`
FOR EACH ROW
BEGIN
    IF NEW.`property_id` IS NOT NULL
       AND (NEW.`review_result` = '待審核'
            OR (NEW.`review_result` = '核可' AND NEW.`scrap_completion_date` IS NULL)) THEN
        IF EXISTS (
            SELECT 1 FROM `SCRAP_APPLICATION`
            WHERE `property_id` = NEW.`property_id`
              AND `application_id` <> OLD.`application_id`
              AND (`review_result` = '待審核'
                   OR (`review_result` = '核可' AND `scrap_completion_date` IS NULL))
        ) THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = '同一設備同時至多只能有一筆未結案的報廢申請';
        END IF;
    END IF;
END //

DELIMITER ;
