SET NAMES utf8mb4;

CREATE DATABASE IF NOT EXISTS `ventas`
    CHARACTER SET utf8mb4
    COLLATE utf8mb4_unicode_ci;

USE `ventas`;

CREATE TABLE `empleados` (
    `id` INT NOT NULL AUTO_INCREMENT,
    `clave` VARCHAR(50) NOT NULL,
    `nombre` VARCHAR(150) NOT NULL,
    `contraseña` CHAR(64) NOT NULL,
    `tipo_usuario` ENUM('admin', 'empleado') NOT NULL,
    PRIMARY KEY (`id`),
    UNIQUE KEY `uq_empleados_clave` (`clave`)
) ENGINE=InnoDB;

CREATE TABLE `productos` (
    `id` INT NOT NULL AUTO_INCREMENT,
    `isbn` VARCHAR(50) NOT NULL,
    `nombre` VARCHAR(200) NOT NULL,
    `descripcion` TEXT NOT NULL,
    `tipo_pasta` VARCHAR(30) NOT NULL,
    `precio` DECIMAL(10,2) NOT NULL,
    `stock` INT NOT NULL,
    PRIMARY KEY (`id`),
    UNIQUE KEY `uq_productos_isbn` (`isbn`)
) ENGINE=InnoDB;

CREATE TABLE `ventas` (
    `idVenta` INT NOT NULL AUTO_INCREMENT,
    `fecha` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    `id_empleado` INT NULL,
    `subtotal` DECIMAL(10,2) NOT NULL,
    `iva` DECIMAL(10,2) NOT NULL,
    `total` DECIMAL(10,2) NOT NULL,
    PRIMARY KEY (`idVenta`),
    CONSTRAINT `fk_ventas_empleado`
        FOREIGN KEY (`id_empleado`) REFERENCES `empleados` (`id`)
        ON DELETE RESTRICT ON UPDATE RESTRICT
) ENGINE=InnoDB;

CREATE TABLE `detalle_ventas` (
    `id` INT NOT NULL AUTO_INCREMENT,
    `idVenta` INT NOT NULL,
    `idProducto` INT NOT NULL,
    `cantidad` INT NOT NULL,
    `precioUnitario` DECIMAL(10,2) NOT NULL,
    `importe` DECIMAL(10,2) NOT NULL,
    PRIMARY KEY (`id`),
    CONSTRAINT `fk_detalle_venta`
        FOREIGN KEY (`idVenta`) REFERENCES `ventas` (`idVenta`)
        ON DELETE RESTRICT ON UPDATE RESTRICT,
    CONSTRAINT `fk_detalle_producto`
        FOREIGN KEY (`idProducto`) REFERENCES `productos` (`id`)
        ON DELETE RESTRICT ON UPDATE RESTRICT
) ENGINE=InnoDB;

CREATE TABLE `auditoria_productos` (
    `id` INT NOT NULL AUTO_INCREMENT,
    `fecha` DATE NOT NULL,
    `hora` TIME NOT NULL,
    `usuario` VARCHAR(288) NOT NULL,
    `operacion` VARCHAR(20) NOT NULL,
    `valor_anterior` TEXT NULL,
    `valor_nuevo` TEXT NULL,
    PRIMARY KEY (`id`)
) ENGINE=InnoDB;

DELIMITER $$

CREATE TRIGGER `trg_productos_insert`
AFTER INSERT ON `productos`
FOR EACH ROW
BEGIN
    INSERT INTO `auditoria_productos`
        (`fecha`, `hora`, `usuario`, `operacion`, `valor_anterior`, `valor_nuevo`)
    VALUES (
        CURDATE(), CURTIME(), USER(), 'INSERT', NULL,
        JSON_OBJECT('id', NEW.id, 'isbn', NEW.isbn, 'nombre', NEW.nombre,
            'descripcion', NEW.descripcion, 'tipo_pasta', NEW.tipo_pasta,
            'precio', NEW.precio, 'stock', NEW.stock)
    );
END$$

CREATE TRIGGER `trg_productos_update`
AFTER UPDATE ON `productos`
FOR EACH ROW
BEGIN
    INSERT INTO `auditoria_productos`
        (`fecha`, `hora`, `usuario`, `operacion`, `valor_anterior`, `valor_nuevo`)
    VALUES (
        CURDATE(), CURTIME(), USER(), 'UPDATE',
        JSON_OBJECT('id', OLD.id, 'isbn', OLD.isbn, 'nombre', OLD.nombre,
            'descripcion', OLD.descripcion, 'tipo_pasta', OLD.tipo_pasta,
            'precio', OLD.precio, 'stock', OLD.stock),
        JSON_OBJECT('id', NEW.id, 'isbn', NEW.isbn, 'nombre', NEW.nombre,
            'descripcion', NEW.descripcion, 'tipo_pasta', NEW.tipo_pasta,
            'precio', NEW.precio, 'stock', NEW.stock)
    );
END$$

CREATE TRIGGER `trg_productos_delete`
AFTER DELETE ON `productos`
FOR EACH ROW
BEGIN
    INSERT INTO `auditoria_productos`
        (`fecha`, `hora`, `usuario`, `operacion`, `valor_anterior`, `valor_nuevo`)
    VALUES (
        CURDATE(), CURTIME(), USER(), 'DELETE',
        JSON_OBJECT('id', OLD.id, 'isbn', OLD.isbn, 'nombre', OLD.nombre,
            'descripcion', OLD.descripcion, 'tipo_pasta', OLD.tipo_pasta,
            'precio', OLD.precio, 'stock', OLD.stock),
        NULL
    );
END$$

-- Los metodos que llaman al SP no envian id_empleado.
-- La pantalla de ventas usa INSERT directo y si lo proporciona.
CREATE PROCEDURE `spRegistrarVenta` (
    IN p_subtotal DECIMAL(10,2),
    IN p_iva DECIMAL(10,2),
    IN p_total DECIMAL(10,2),
    IN p_ids JSON,
    IN p_cantidades JSON,
    IN p_precios JSON
)
BEGIN
    DECLARE v_i INT DEFAULT 0;
    DECLARE v_n INT;
    DECLARE v_venta INT;
    DECLARE v_producto INT;
    DECLARE v_cantidad INT;
    DECLARE v_precio DECIMAL(10,2);

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    START TRANSACTION;

    IF p_ids IS NULL OR p_cantidades IS NULL OR p_precios IS NULL
       OR JSON_TYPE(p_ids) <> 'ARRAY'
       OR JSON_TYPE(p_cantidades) <> 'ARRAY'
       OR JSON_TYPE(p_precios) <> 'ARRAY' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Carrito invalido';
    END IF;

    SET v_n = JSON_LENGTH(p_ids);

    IF v_n = 0 OR v_n <> JSON_LENGTH(p_cantidades)
       OR v_n <> JSON_LENGTH(p_precios) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Carrito invalido';
    END IF;

    INSERT INTO `ventas` (`fecha`, `subtotal`, `iva`, `total`)
    VALUES (NOW(), p_subtotal, p_iva, p_total);

    SET v_venta = LAST_INSERT_ID();

    WHILE v_i < v_n DO
        SET v_producto = CAST(JSON_UNQUOTE(
            JSON_EXTRACT(p_ids, CONCAT('$[', v_i, ']'))) AS SIGNED);
        SET v_cantidad = CAST(JSON_UNQUOTE(
            JSON_EXTRACT(p_cantidades, CONCAT('$[', v_i, ']'))) AS SIGNED);
        SET v_precio = CAST(JSON_UNQUOTE(
            JSON_EXTRACT(p_precios, CONCAT('$[', v_i, ']'))) AS DECIMAL(10,2));

        IF v_producto IS NULL OR v_cantidad IS NULL OR v_precio IS NULL
           OR v_cantidad <= 0 OR v_precio < 0 THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Detalle invalido';
        END IF;

        UPDATE `productos`
        SET `stock` = `stock` - v_cantidad
        WHERE `id` = v_producto AND `stock` >= v_cantidad;

        IF ROW_COUNT() = 0 THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Producto inexistente o stock insuficiente';
        END IF;

        INSERT INTO `detalle_ventas`
            (`idVenta`, `idProducto`, `cantidad`, `precioUnitario`, `importe`)
        VALUES (
            v_venta, v_producto, v_cantidad,
            v_precio, v_cantidad * v_precio
        );

        SET v_i = v_i + 1;
    END WHILE;

    COMMIT;
END$$

DELIMITER ;
select *from empleados;
INSERT INTO `empleados` (`clave`, `nombre`, `contraseña`, `tipo_usuario`) 
VALUES ('001', 'marco', SHA2('sixseven1122', 256), 'admin');
