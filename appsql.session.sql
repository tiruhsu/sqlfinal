USE app_db;
DROP TABLE IF EXISTS `students`;
CREATE TABLE `students`(
    `sid` INT AUTO_INCREMENT PRIMARY KEY,
    `name` VARCHAR (15)
);
INSERT INTO `students` (`sid`,`name`) VALUES (11,'ally');
INSERT INTO `students` (`name`) VALUES ('ally');

