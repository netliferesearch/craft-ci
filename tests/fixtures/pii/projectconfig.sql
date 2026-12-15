-- clean rows plus a published contact address in projectconfig (the committed config/project YAML)
INSERT INTO `users` VALUES (1,'user1','user1@example.test',NULL,NULL,NULL);
INSERT INTO `projectconfig` VALUES ('system.name','Site'),('email.fromEmail','kari.nordmann@gmail.com');
