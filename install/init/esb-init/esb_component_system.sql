-- MariaDB dump 10.19  Distrib 10.11.13-MariaDB, for debian-linux-gnu (x86_64)
--
-- Host: 192.168.0.111    Database: opsany_paas
-- ------------------------------------------------------
-- Server version	8.4.10

/*!40101 SET @OLD_CHARACTER_SET_CLIENT=@@CHARACTER_SET_CLIENT */;
/*!40101 SET @OLD_CHARACTER_SET_RESULTS=@@CHARACTER_SET_RESULTS */;
/*!40101 SET @OLD_COLLATION_CONNECTION=@@COLLATION_CONNECTION */;
/*!40101 SET NAMES utf8 */;
/*!40103 SET @OLD_TIME_ZONE=@@TIME_ZONE */;
/*!40103 SET TIME_ZONE='+00:00' */;
/*!40014 SET @OLD_UNIQUE_CHECKS=@@UNIQUE_CHECKS, UNIQUE_CHECKS=0 */;
/*!40014 SET @OLD_FOREIGN_KEY_CHECKS=@@FOREIGN_KEY_CHECKS, FOREIGN_KEY_CHECKS=0 */;
/*!40101 SET @OLD_SQL_MODE=@@SQL_MODE, SQL_MODE='NO_AUTO_VALUE_ON_ZERO' */;
/*!40111 SET @OLD_SQL_NOTES=@@SQL_NOTES, SQL_NOTES=0 */;

--
-- Table structure for table `esb_component_system`
--

DROP TABLE IF EXISTS `esb_component_system`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8 */;
CREATE TABLE `esb_component_system` (
  `id` int NOT NULL AUTO_INCREMENT,
  `name` varchar(64) NOT NULL,
  `label` varchar(128) NOT NULL,
  `component_admin` varchar(128) NOT NULL,
  `interface_admin` varchar(128) NOT NULL,
  `system_link` varchar(1024) NOT NULL,
  `belong_to` varchar(128) NOT NULL,
  `remark` longtext NOT NULL,
  `execute_timeout` int DEFAULT NULL,
  `query_timeout` int DEFAULT NULL,
  `doc_category_id` int DEFAULT NULL,
  PRIMARY KEY (`id`) USING BTREE
) ENGINE=InnoDB AUTO_INCREMENT=30 DEFAULT CHARSET=utf8 ROW_FORMAT=COMPACT;
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Dumping data for table `esb_component_system`
--

LOCK TABLES `esb_component_system` WRITE;
/*!40000 ALTER TABLE `esb_component_system` DISABLE KEYS */;
INSERT INTO `esb_component_system` VALUES
(1,'BK_LOGIN','统一登录','','admin','','','统一登录，管理用户登录验证，及用户信息',NULL,NULL,2),
(2,'CC','配置平台','','admin','','','配置平台是一款面向应用的CMDB，在ITIL体系里，CMDB是构建其它流程的基石，而在蓝鲸智云体系里，配置平台就扮演着基石的角色，为应用提供了各种运维场景的配置数据服务。',NULL,NULL,3),
(3,'GSE','管控平台','','admin','','','管控平台',NULL,NULL,4),
(4,'JOB','作业平台','','admin','','','作业平台（Job）是一套基于蓝鲸智云管控平台Agent管道之上的基础操作平台，具备大并发处理能力；除了支持脚本执行、文件拉取/分发、定时任务等一系列可实现的基础运维场景以外，还运用流程化的理念很好的将零碎的单个任务组装成一个作业流程；而每个任务都可做为一个原子节点，提供给其它系统和平台调度，实现调度自动化。',NULL,NULL,4),
(5,'CMSI','消息管理','','admin','','','消息管理，用于支持向用户发送多种类型的消息，包括邮件、短信、语音通知等',NULL,NULL,2),
(6,'SOPS','标准运维','','admin','','','标准运维',NULL,NULL,5),
(7,'CMDB','OpsAny资源平台','','admin','','','OpsAny资源平台',NULL,NULL,3),
(8,'CONTROL','OpsAny管控平台','','admin','','','OpsAny管控平台',NULL,NULL,3),
(9,'WORKBENCH','OpsAny工作台','','admin','','','OpsAny工作台',30,30,3),
(10,'TASK','OpsAny作业平台','','admin','','','OpsAny作业平台',NULL,NULL,3),
(11,'RBAC','OpsAny企业管理后台','','admin','','','OpsAny企业管理后台',NULL,NULL,3),
(12,'MONITOR','OpsAny监控平台','','admin','','','OpsAny监控平台',30,30,5),
(13,'CMP','OpsAny云管平台','','admin','','','OpsAny云管平台',NULL,NULL,3),
(14,'DEVOPS','OpsAny应用平台','','admin','','','OpsAny应用平台',NULL,NULL,3),
(15,'BASTION','OpsAny堡垒机','','admin','','','OpsAny堡垒机',NULL,NULL,3),
(16,'PROM','OpsAny应用监控','','admin','','','OpsAny应用监控',NULL,NULL,3),
(18,'K8S','OpsAny容器平台','','admin','','','OpsAny容器平台',NULL,NULL,4),
(19,'EVENT','OpsAny稳定性平台','','admin','','','OpsAny稳定性平台',NULL,NULL,4),
(21,'KBASE','OpsAny知识库','','admin','','','OpsAny知识库',300,300,3),
(23,'APM','OpsAny可观测平台Elastic版','','admin','','','OpsAny可观测平台Elastic版',300,60,3),
(24,'REPO','OpsAny制品仓库','','admin','','','OpsAny制品仓库',300,60,3),
(25,'DEPLOY','OpsAny持续部署','','admin','','','OpsAny持续部署',60,60,4),
(26,'PIPELINE','OpsAny流水线','','admin','','','OpsAny流水线',60,60,3),
(27,'CODE','OpsAny代码仓库','','admin','','','OpsAny代码仓库',300,60,3),
(28,'LLMOPS','OpsAny大模型开发平台','','admin','','','OpsAny大模型开发平台',300,60,3),
(29,'BK_PAAS','开发中心','','admin','','','开发中心',NULL,NULL,2);
/*!40000 ALTER TABLE `esb_component_system` ENABLE KEYS */;
UNLOCK TABLES;
/*!40103 SET TIME_ZONE=@OLD_TIME_ZONE */;

/*!40101 SET SQL_MODE=@OLD_SQL_MODE */;
/*!40014 SET FOREIGN_KEY_CHECKS=@OLD_FOREIGN_KEY_CHECKS */;
/*!40014 SET UNIQUE_CHECKS=@OLD_UNIQUE_CHECKS */;
/*!40101 SET CHARACTER_SET_CLIENT=@OLD_CHARACTER_SET_CLIENT */;
/*!40101 SET CHARACTER_SET_RESULTS=@OLD_CHARACTER_SET_RESULTS */;
/*!40101 SET COLLATION_CONNECTION=@OLD_COLLATION_CONNECTION */;
/*!40111 SET SQL_NOTES=@OLD_SQL_NOTES */;

-- Dump completed on 2026-09-19 19:29:41
