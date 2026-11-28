using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using ToNoRango.Infrastructure.Persistence;

#nullable disable

namespace ToNoRango.Infrastructure.Persistence.Migrations
{
    /// <summary>Delivery zone keeps the postal code and the address data it resolves (everything but the number).</summary>
    [DbContext(typeof(ToNoRangoDbContext))]
    [Migration("20261128120000_CepNoBairro")]
    public partial class CepNoBairro : Migration
    {
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<string>(name: "PostalCode", schema: "delivery", table: "delivery_zones", type: "character varying(8)", maxLength: 8, nullable: true);
            migrationBuilder.AddColumn<string>(name: "Street", schema: "delivery", table: "delivery_zones", type: "character varying(120)", maxLength: 120, nullable: true);
            migrationBuilder.AddColumn<string>(name: "City", schema: "delivery", table: "delivery_zones", type: "character varying(80)", maxLength: 80, nullable: true);
            migrationBuilder.AddColumn<string>(name: "State", schema: "delivery", table: "delivery_zones", type: "character varying(2)", maxLength: 2, nullable: true);
        }

        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropColumn(name: "PostalCode", schema: "delivery", table: "delivery_zones");
            migrationBuilder.DropColumn(name: "Street", schema: "delivery", table: "delivery_zones");
            migrationBuilder.DropColumn(name: "City", schema: "delivery", table: "delivery_zones");
            migrationBuilder.DropColumn(name: "State", schema: "delivery", table: "delivery_zones");
        }
    }
}
