-- clean dump: addresses and values as scripts/scrub.sql leaves them
INSERT INTO `users` VALUES (1,'user1','user1@example.test',NULL,NULL,NULL),(2,'user2','user2@example.test',NULL,NULL,NULL),(3,'admin','editor@example.com',NULL,NULL,NULL),(4,'staff','kontakt@netlife.no',NULL,NULL,NULL);
INSERT INTO `gqltokens` VALUES (1,'public','__PUBLIC__'),(2,'other','scrubbed-2');
INSERT INTO `entries` VALUES (1,'Contact: post@feed.no','Order 2024-01-31 12:00:00');
