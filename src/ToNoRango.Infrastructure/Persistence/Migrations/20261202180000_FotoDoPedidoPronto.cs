using System;
using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using ToNoRango.Infrastructure.Persistence;

#nullable disable

namespace ToNoRango.Infrastructure.Persistence.Migrations
{
    /// <summary>Photo of the finished order, shown on the customer's timeline.</summary>
    [DbContext(typeof(ToNoRangoDbContext))]
    [Migration("20261202180000_FotoDoPedidoPronto")]
    public partial class FotoDoPedidoPronto : Migration
    {
        protected override void Up(MigrationBuilder migrationBuilder) =>
            migrationBuilder.AddColumn<Guid>(name: "ReadyPhotoId", schema: "orders", table: "orders", type: "uuid", nullable: true);

        protected override void Down(MigrationBuilder migrationBuilder) =>
            migrationBuilder.DropColumn(name: "ReadyPhotoId", schema: "orders", table: "orders");
    }
}
