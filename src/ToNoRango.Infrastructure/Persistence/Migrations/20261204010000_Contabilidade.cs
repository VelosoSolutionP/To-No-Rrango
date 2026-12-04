using System;
using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using ToNoRango.Infrastructure.Persistence;

#nullable disable

namespace ToNoRango.Infrastructure.Persistence.Migrations
{
    /// <summary>Who does the store's bookkeeping and the monthly delivery to them.</summary>
    [DbContext(typeof(ToNoRangoDbContext))]
    [Migration("20261204010000_Contabilidade")]
    public partial class Contabilidade : Migration
    {
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "accounting_contacts",
                schema: "fiscal",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    TenantId = table.Column<Guid>(type: "uuid", nullable: false),
                    EstablishmentId = table.Column<Guid>(type: "uuid", nullable: false),
                    Name = table.Column<string>(type: "character varying(120)", maxLength: 120, nullable: false),
                    Email = table.Column<string>(type: "character varying(200)", maxLength: 200, nullable: true),
                    Phone = table.Column<string>(type: "character varying(13)", maxLength: 13, nullable: true),
                    SoftwareName = table.Column<string>(type: "character varying(60)", maxLength: 60, nullable: true),
                    MonthlyDelivery = table.Column<bool>(type: "boolean", nullable: false),
                    DeliveryDay = table.Column<int>(type: "integer", nullable: false),
                    Token = table.Column<string>(type: "character varying(48)", maxLength: 48, nullable: false),
                    LastPeriod = table.Column<string>(type: "character varying(7)", maxLength: 7, nullable: true),
                    LastSentAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    LastSentBy = table.Column<string>(type: "character varying(40)", maxLength: 40, nullable: true),
                    LastAttemptAt = table.Column<DateTimeOffset>(type: "timestamp with time zone", nullable: true),
                    LastError = table.Column<string>(type: "character varying(300)", maxLength: 300, nullable: true)
                },
                constraints: table => table.PrimaryKey("PK_accounting_contacts", column => column.Id));

            migrationBuilder.CreateIndex(name: "IX_accounting_contacts_EstablishmentId", schema: "fiscal", table: "accounting_contacts", column: "EstablishmentId", unique: true);
            migrationBuilder.CreateIndex(name: "IX_accounting_contacts_Token", schema: "fiscal", table: "accounting_contacts", column: "Token", unique: true);
            migrationBuilder.CreateIndex(name: "IX_accounting_contacts_TenantId", schema: "fiscal", table: "accounting_contacts", column: "TenantId");
        }

        protected override void Down(MigrationBuilder migrationBuilder) =>
            migrationBuilder.DropTable(name: "accounting_contacts", schema: "fiscal");
    }
}
