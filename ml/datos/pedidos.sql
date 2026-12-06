-- Dataset del Proyecto 3: una fila por pedido con reseña.
-- Exportar el resultado a pedidos.csv (97 917 filas).

select f.order_id,
       max(f.estado_pedido)            as estado_pedido,
       count(*)                        as n_items,
       count(distinct f.vendedor_key)  as n_vendedores,
       sum(f.precio)                   as precio_total,
       sum(f.flete)                    as flete_total,
       sum(p.peso_g)                   as peso_total_g,
       max(p.categoria) keep (dense_rank first order by f.order_item_id) as categoria,
       max(c.estado)                   as estado_cliente,
       max(v.estado) keep (dense_rank first order by f.order_item_id) as estado_vendedor,
       max(d.mes)                      as mes,
       max(d.dia_semana)               as dia_semana,
       max(d.fin_de_semana)            as fin_de_semana,
       max(f.hora_compra)              as hora_compra,
       max(f.dias_entrega)             as dias_entrega,
       max(f.dias_atraso)              as dias_atraso,
       max(f.a_tiempo)                 as a_tiempo,
       max(f.puntaje_resena)           as puntaje_resena
from olist_dw.fact_ventas f
join olist_dw.dim_producto p on p.producto_key = f.producto_key
join olist_dw.dim_cliente  c on c.cliente_key  = f.cliente_key
join olist_dw.dim_vendedor v on v.vendedor_key = f.vendedor_key
join olist_dw.dim_fecha    d on d.fecha_key    = f.fecha_key
where f.puntaje_resena is not null
group by f.order_id;
