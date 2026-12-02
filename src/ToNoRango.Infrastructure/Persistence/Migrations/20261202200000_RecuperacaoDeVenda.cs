using System;
using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using ToNoRango.Infrastructure.Persistence;

#nullable disable

namespace ToNoRango.Infrastructure.Persistence.Migrations
{
    /// <summary>Marks the order whose customer was reminded to pay, so each one is reminded once.</summary>
    [DbContext(typeof(ToNoRangoDbContext))]
    [Migration("20261202200000_RecuperacaoDeVenda")]
    public partial class RecuperacaoDeVenda : Migration
    {
        protected override void Up(MigrationBuilder migrationBuilder) =>
            migrationBuilder.AddColumn<DateTimeOffset>(name: "RecoveryReminderAt", schema: "orders", table: "orders", type: "timestamp with time zone", nullable: true);

        protected override void Down(MigrationBuilder migrationBuilder) =>
            migrationBuilder.DropColumn(name: "RecoveryReminderAt", schema: "orders", table: "orders");
    }
}
