-- Change the category name if this installation uses a different misc category.
INSERT INTO `items`
    (`name`, `display_name`, `description`, `max_quantity`, `max_stack_size`, `weight`, `usable`, `category_id`, `type`, `instance_mode`)
SELECT 'storage_chest', 'Storage Chest', 'A portable storage chest.', 5, 1, 5.00, 1, `id`, 'item_item', 'stack'
FROM `categories` WHERE `name` = 'tools' LIMIT 1
ON DUPLICATE KEY UPDATE
    `display_name`=VALUES(`display_name`), `description`=VALUES(`description`),
    `max_quantity`=VALUES(`max_quantity`), `max_stack_size`=VALUES(`max_stack_size`),
    `weight`=VALUES(`weight`), `usable`=VALUES(`usable`);
