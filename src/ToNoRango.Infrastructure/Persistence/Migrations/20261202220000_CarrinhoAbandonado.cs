using System;
using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using ToNoRango.Infrastructure.Persistence;

#nullable disable

namespace ToNoRango.Infrastructure.Persistence.Migrations
{
    /// <summary>Carts left at checkout, kept only to remind the customer once.</summary>
    [DbContext(typeof(ToNoRangoDbContext))]
    [Migration("20261202220000_CarrinhoAbandonado")]
    public partial class CarrinhoAbandonado : Migration
    {
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "cart_drafts",
                schema: "marketing",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    TenantId = table.Column<Guid>(type: "uuid", nullable: false),
                    EstablishmentId = table.Column<Guid>(type: "uuid", nullable: false),
                    PhoneKey = table.Column<string>(type: "character varying(20)", maxLength: 20, nullable: false),
                    Phone = table.Column<string>(type: "character varying(20)", maxLength: 20, nullable: false),
                    CustomerName = table.Column<string>(type: "character varying(120)", maxLength: 120, nullable: false),
                    ItemsJson = table.Column<string>(type: "text", nullable: false),
                    Summary = table.Column<string>(type: "character varying(300)", maxLength: 300, nullable: false),
                    SubtotalInCents = table.Column<long>(type: "bigint", nullable: false),
                    CreatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    UpdatedAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: false),
                    ReminderAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true)
                },
                constraints: table => table.PrimaryKey("PK_cart_drafts", column => column.Id));

            migrationBuilder.CreateIndex(name: "IX_cart_drafts_TenantId", schema: "marketing", table: "cart_drafts", column: "TenantId");
            migrationBuilder.CreateIndex(name: "IX_cart_drafts_UpdatedAt", schema: "marketing", table: "cart_drafts", column: "UpdatedAt");
            migrationBuilder.CreateIndex(name: "IX_cart_drafts_EstablishmentId_PhoneKey", schema: "marketing", table: "cart_drafts", columns: new[] { "EstablishmentId", "PhoneKey" }, unique: true);
        }

        protected override void Down(MigrationBuilder migrationBuilder) =>
            migrationBuilder.DropTable(name: "cart_drafts", schema: "marketing");
    }
}
