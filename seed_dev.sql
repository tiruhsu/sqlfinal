-- 高雄大學設備管理系統 - 本地開發測試資料腳本（可重複安全執行）
-- 注意：本腳本不會修改資料表結構，僅針對固定開發測試編號進行冪等重建

SET NAMES utf8mb4;
USE `app_db`;

START TRANSACTION;

-- 1. 清除既有開發測試資料（依外鍵相依性反向刪除）
DELETE FROM `AUTH_TOKEN` WHERE `user_id` IN (1, 2, 3);

DELETE FROM `EQUIPMENT_MAINTENANCE`
WHERE `property_id` IN ('NUK-112-0001', 'NUK-108-0002', 'NUK-107-0003', 'NUK-113-0004', 'NUK-109-0005')
   OR `repair_id` IN (1, 2, 3, 4);

DELETE FROM `EQUIPMENT_CHANGE_LOG`
WHERE `property_id` IN ('NUK-112-0001', 'NUK-108-0002', 'NUK-107-0003', 'NUK-113-0004', 'NUK-109-0005');

DELETE FROM `SCRAP_APPLICATION`
WHERE `property_id` IN ('NUK-112-0001', 'NUK-108-0002', 'NUK-107-0003', 'NUK-113-0004', 'NUK-109-0005');

DELETE FROM `EQUIPMENT`
WHERE `property_id` IN ('NUK-112-0001', 'NUK-108-0002', 'NUK-107-0003', 'NUK-113-0004', 'NUK-109-0005');

-- 2. 單位（涵蓋 3 種 unit_type ENUM：教學單位、行政單位、研究單位）
INSERT INTO `UNIT` (`unit_id`, `unit_name`, `unit_type`)
VALUES
    (1, '資訊工程學系', '教學單位'),
    (2, '總務處保管組', '行政單位'),
    (3, '人工智慧研究中心', '研究單位') AS new
ON DUPLICATE KEY UPDATE
    `unit_name` = new.`unit_name`,
    `unit_type` = new.`unit_type`;

-- 3. 使用者帳號（預設密碼皆為 Passw0rd!）
INSERT INTO `USER_ACCOUNT` (`user_id`, `job_title`, `name`, `phone`, `email`, `account`, `password_hash`, `unit_id`, `is_active`)
VALUES
    (1, '教授', '王大明', '07-5919001', 'wang@nuk.edu.tw', 'custodian_wang', '$2y$10$vZnTQNHNHflILkDcrkl6KOtmjcnmQWYwmfis20YGsebHUin9BR1F6', 1, 1),
    (2, '組員', '林小美', '07-5919002', 'lin@nuk.edu.tw', 'manager_lin', '$2y$10$vZnTQNHNHflILkDcrkl6KOtmjcnmQWYwmfis20YGsebHUin9BR1F6', 2, 1),
    (3, '專員', '陳管理', '07-5919003', 'chen@nuk.edu.tw', 'handler_chen', '$2y$10$vZnTQNHNHflILkDcrkl6KOtmjcnmQWYwmfis20YGsebHUin9BR1F6', 2, 1) AS new
ON DUPLICATE KEY UPDATE
    `job_title` = new.`job_title`,
    `name` = new.`name`,
    `phone` = new.`phone`,
    `email` = new.`email`,
    `account` = new.`account`,
    `password_hash` = new.`password_hash`,
    `unit_id` = new.`unit_id`,
    `is_active` = new.`is_active`;

-- 4. 財產保管人（王大明為教師保管人；林小美為職員保管人且兼任設備管理人員）
INSERT INTO `CUSTODIAN` (`user_id`, `person_type`)
VALUES
    (1, '教師'),
    (2, '職員') AS new
ON DUPLICATE KEY UPDATE
    `person_type` = new.`person_type`;

-- 確保 user_id = 3 不具 CUSTODIAN 角色（測試非保管人回傳 403）
DELETE FROM `CUSTODIAN` WHERE `user_id` = 3;

-- 5. 設備管理人員（重疊特殊化：林小美同時為 CUSTODIAN 與 EQUIPMENT_MANAGER）
INSERT INTO `EQUIPMENT_MANAGER` (`user_id`, `office_ext`, `permission`)
VALUES
    (2, '8234', '設備抽查') AS new
ON DUPLICATE KEY UPDATE
    `office_ext` = new.`office_ext`,
    `permission` = new.`permission`;

-- 6. 報廢處理人員（陳管理僅具報廢處理人員角色，不具保管人身分）
INSERT INTO `SCRAP_HANDLER` (`user_id`, `office_ext`, `permission`)
VALUES
    (3, '8235', '設備報廢') AS new
ON DUPLICATE KEY UPDATE
    `office_ext` = new.`office_ext`,
    `permission` = new.`permission`;

-- 7. 設備（涵蓋：一般使用中、已屆齡、報廢申請中、跨保管人、閏日購入）
INSERT INTO `EQUIPMENT` (
    `property_id`, `equipment_name`, `spec_model`, `purchase_date`,
    `useful_life_years`, `purchase_amount`, `funding_source`, `location`,
    `status`, `custodian_id`, `unit_id`
) VALUES
    -- 王大明：一般使用中（未屆齡）
    ('NUK-112-0001', '高效能運算工作站', 'Dell Precision 7960', '2024-03-15',
     5, 185000.00, '教育部深耕計畫', '工學院 402 實驗室',
     '使用中', 1, 1),
    -- 王大明：使用中但已屆齡（2019-09-01 + 5年 = 2024-09-01）
    ('NUK-108-0002', '雷射投影機', 'Epson EB-L510U', '2019-09-01',
     5, 62000.00, '校務基金', '工學院 301 教室',
     '使用中', 1, 1),
    -- 王大明：已屆齡且報廢申請中（禁止透過設備修改 API 更新）
    ('NUK-107-0003', '舊型網路交換器', 'Cisco Catalyst 2960', '2018-06-10',
     5, 45000.00, '國科會補助款', '理學院 205 機房',
     '報廢申請中', 1, 3),
    -- 林小美：一般使用中（用於測試王大明跨保管人存取回傳 403）
    ('NUK-113-0004', '條碼標籤印表機', 'Zebra ZD421', '2025-01-20',
     4, 24500.00, '校務基金', '行政大樓 103 保管組',
     '使用中', 2, 2),
    -- 林小美：閏日購入且已屆齡（2020-02-29 + 5年 = 2025-02-28）
    ('NUK-109-0005', '深度學習伺服器', 'ASUS ESC4000 G4', '2020-02-29',
     5, 320000.00, '產學合作計畫', '理學院 AI 研究中心 501',
     '使用中', 2, 3);

-- 8. 設備異動紀錄（涵蓋 3 種 change_type ENUM 與遞增 change_seq）
INSERT INTO `EQUIPMENT_CHANGE_LOG` (
    `property_id`, `change_seq`, `change_date`, `change_type`, `before_value`, `after_value`
) VALUES
    ('NUK-112-0001', 1, '2024-05-10 10:15:00', '存放位置變更',
     '工學院 301 室', '工學院 402 實驗室'),
    ('NUK-112-0001', 2, '2024-06-20 14:30:00', '其他資料修正',
     '{"spec_model": "Dell Precision 7920"}', '{"spec_model": "Dell Precision 7960"}'),
    ('NUK-108-0002', 1, '2023-08-01 09:00:00', '保管人變更',
     '2 (林小美)', '1 (王大明)');

-- 9. 設備維修紀錄（涵蓋 3 種 repair_status ENUM：已完成、維修中、待維修）
INSERT INTO `EQUIPMENT_MAINTENANCE` (
    `repair_id`, `property_id`, `repair_date`, `fault_reason`,
    `repair_content`, `repair_status`, `completion_date`
) VALUES
    (1, 'NUK-112-0001', '2025-02-10', '散熱風扇異音過大',
     '更換原廠散熱風扇並清理機殼灰塵', '已完成', '2025-02-14'),
    (2, 'NUK-108-0002', '2026-11-20', '投影畫面偏黃且亮度不足',
     '已送回原廠檢測光機模組', '維修中', NULL),
    (3, 'NUK-113-0004', '2026-12-15', '列印標籤紙偶發卡紙',
     NULL, '待維修', NULL),
    (4, 'NUK-107-0003', '2024-01-10', '部分網路埠無法連線',
     '已檢測為內部主機板老化，建議辦理報廢', '已完成', '2024-01-15');

COMMIT;
