-- clean dump: addresses and values as scripts/scrub.sql leaves them
INSERT INTO `users` VALUES (1,'user1','user1@example.test',NULL,NULL,NULL),(2,'user2','user2@example.test',NULL,NULL,NULL),(3,'admin','editor@example.com',NULL,NULL,NULL),(4,'staff','kontakt@netlife.no',NULL,NULL,NULL);
INSERT INTO `gqltokens` VALUES (1,'public','__PUBLIC__'),(2,'other','scrubbed-2');
INSERT INTO `entries` VALUES (1,'Contact: post@feed.no','Order 2024-01-31 12:00:00');
INSERT INTO `elements` VALUES (1,'41234567-ab3c-4d5e-9f01-234567890abc','Entry'),(2,'91234567-1111-2222-3333-444455556666','Entry');
CREATE TABLE `notes` (`id` int);
