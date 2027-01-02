-- =====================================================================
-- 高雄大學設備管理系統 - Dashboard 統計與抽查查詢輔助程序 (MySQL 8.4)
-- （不修改組員的 inspection_subsystem.sql / scrap_subsystem.sql.sql）
-- =====================================================================
SET NAMES utf8mb4 COLLATE utf8mb4_unicode_ci;
USE `app_db`;

DELIMITER //

DROP PROCEDURE IF EXISTS `sp_get_dashboard`//
CREATE PROCEDURE `sp_get_dashboard`(IN p_actor_id INT)
BEGIN
    DECLARE v_is_c BOOLEAN;
    DECLARE v_is_m BOOLEAN;
    DECLARE v_is_h BOOLEAN;

    CALL `sp_require_active_user`(p_actor_id);
    SET v_is_c = EXISTS (SELECT 1 FROM `CUSTODIAN` WHERE `user_id` = p_actor_id);
    SET v_is_m = EXISTS (SELECT 1 FROM `EQUIPMENT_MANAGER` WHERE `user_id` = p_actor_id);
    SET v_is_h = EXISTS (SELECT 1 FROM `SCRAP_HANDLER` WHERE `user_id` = p_actor_id);

    SELECT
        IF(v_is_c, (SELECT COUNT(*) FROM `v_equipment_detail` WHERE `custodian_id` = p_actor_id), NULL) AS `my_equipment_count`,
        IF(v_is_c, (SELECT COUNT(*) FROM `v_equipment_detail` WHERE `custodian_id` = p_actor_id AND `is_expired` = 1), NULL) AS `my_expired_count`,
        IF(v_is_c, (SELECT COUNT(*) FROM `v_defect_tracking` WHERE `custodian_id` = p_actor_id AND `improvement_status` IN ('待改善', '退回重改')), NULL) AS `my_pending_defects`,
        IF(v_is_c, (SELECT COUNT(*) FROM `EQUIPMENT` WHERE `custodian_id` = p_actor_id AND `status` = '報廢申請中'), NULL) AS `my_scrapping_count`,
        IF(v_is_m, (SELECT COUNT(*) FROM `USER_ACCOUNT`), NULL) AS `total_users`,
        IF(v_is_m, (SELECT COUNT(*) FROM `USER_ACCOUNT` WHERE `is_active` = 1), NULL) AS `active_users`,
        IF(v_is_m, (SELECT COUNT(*) FROM `AUDIT_RECORD` WHERE `audit_status` <> '已結案'), NULL) AS `open_audits`,
        IF(v_is_m, (SELECT COUNT(*) FROM `v_defect_tracking` WHERE `overdue_days` > 0), NULL) AS `overdue_defects`,
        IF(v_is_h, (SELECT COUNT(*) FROM `SCRAP_APPLICATION` WHERE `review_result` = '待審核'), NULL) AS `scrap_pending_review`,
        IF(v_is_h, (SELECT COUNT(*) FROM `SCRAP_APPLICATION` WHERE `review_result` = '核可' AND `approval_notice_date` IS NULL), NULL) AS `scrap_pending_notice`,
        IF(v_is_h, (SELECT COUNT(*) FROM `SCRAP_APPLICATION` WHERE `review_result` = '核可' AND `approval_notice_date` IS NOT NULL AND `scrap_completion_date` IS NULL), NULL) AS `scrap_pending_complete`;
END//

DROP PROCEDURE IF EXISTS `sp_get_dashboard_charts`//
CREATE PROCEDURE `sp_get_dashboard_charts`(IN p_actor_id INT)
BEGIN
    DECLARE v_all BOOLEAN;
    CALL `sp_require_active_user`(p_actor_id);
    SET v_all = EXISTS (SELECT 1 FROM `EQUIPMENT_MANAGER` WHERE `user_id` = p_actor_id);

    SELECT 'bar' AS `chart`, CAST(YEAR(`purchase_date`) AS CHAR) AS `label`, COUNT(*) AS `value`
      FROM `v_equipment_detail`
     WHERE (v_all OR `custodian_id` = p_actor_id)
       AND YEAR(`purchase_date`) >= YEAR(CURDATE()) - 6
     GROUP BY CAST(YEAR(`purchase_date`) AS CHAR)
    UNION ALL
    SELECT 'donut' AS `chart`, `unit_name` AS `label`, COUNT(*) AS `value`
      FROM `v_equipment_detail`
     WHERE (v_all OR `custodian_id` = p_actor_id)
     GROUP BY `unit_name`
     ORDER BY `chart` ASC, `label` ASC;
END//

DROP PROCEDURE IF EXISTS `sp_get_recent_activity`//
CREATE PROCEDURE `sp_get_recent_activity`(IN p_actor_id INT, IN p_limit INT)
BEGIN
    DECLARE v_is_m BOOLEAN;
    DECLARE v_is_h BOOLEAN;
    DECLARE v_lim INT;

    CALL `sp_require_active_user`(p_actor_id);
    SET v_is_m = EXISTS (SELECT 1 FROM `EQUIPMENT_MANAGER` WHERE `user_id` = p_actor_id);
    SET v_is_h = EXISTS (SELECT 1 FROM `SCRAP_HANDLER` WHERE `user_id` = p_actor_id);
    SET v_lim = COALESCE(NULLIF(p_limit, 0), 15);

    SELECT * FROM (
        SELECT
            DATE_FORMAT(c.`change_date`, '%Y-%m-%d %H:%i') AS `activity_date`,
            '異動' AS `category`,
            c.`property_id`,
            CONCAT(c.`change_type`, '：', COALESCE(c.`after_value`, '')) AS `description`,
            e.`status` AS `status`
        FROM `EQUIPMENT_CHANGE_LOG` AS c
        JOIN `EQUIPMENT` AS e ON e.`property_id` = c.`property_id`
        WHERE v_is_m OR e.`custodian_id` = p_actor_id

        UNION ALL

        SELECT
            DATE_FORMAT(m.`repair_date`, '%Y-%m-%d') AS `activity_date`,
            '維修' AS `category`,
            m.`property_id`,
            m.`fault_reason` AS `description`,
            m.`repair_status` AS `status`
        FROM `EQUIPMENT_MAINTENANCE` AS m
        JOIN `EQUIPMENT` AS e ON e.`property_id` = m.`property_id`
        WHERE v_is_m OR e.`custodian_id` = p_actor_id

        UNION ALL

        SELECT
            DATE_FORMAT(s.`application_date`, '%Y-%m-%d') AS `activity_date`,
            '報廢' AS `category`,
            s.`snapshot_property_id` AS `property_id`,
            CONCAT(s.`snapshot_equipment_name`, '：', s.`scrap_reason`) AS `description`,
            s.`progress` AS `status`
        FROM `v_scrap_application_detail` AS s
        WHERE v_is_h OR s.`applicant_id` = p_actor_id
    ) AS merged
    ORDER BY `activity_date` DESC
    LIMIT v_lim;
END//

DROP PROCEDURE IF EXISTS `sp_list_inspection_tasks`//
CREATE PROCEDURE `sp_list_inspection_tasks`(IN p_actor_id INT)
BEGIN
    CALL `sp_require_manager`(p_actor_id);
    SELECT * FROM `v_inspection_progress` ORDER BY `task_id` DESC;
END//

DROP PROCEDURE IF EXISTS `sp_list_task_audits`//
CREATE PROCEDURE `sp_list_task_audits`(IN p_actor_id INT, IN p_task_id INT)
BEGIN
    CALL `sp_require_manager`(p_actor_id);
    SELECT * FROM `v_audit_record_detail` WHERE `task_id` = p_task_id ORDER BY `audit_id` ASC;
END//

DROP PROCEDURE IF EXISTS `sp_list_equipment_for_inspection`//
CREATE PROCEDURE `sp_list_equipment_for_inspection`(IN p_actor_id INT)
BEGIN
    CALL `sp_require_manager`(p_actor_id);
    SELECT * FROM `v_equipment_detail` ORDER BY `property_id` ASC;
END//

DELIMITER ;
