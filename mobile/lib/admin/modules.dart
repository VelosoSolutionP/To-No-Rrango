import 'package:material_ui/material_ui.dart';

import 'accounting.dart';
import 'camera_page.dart';
import 'delivery.dart';
import 'finance.dart';
import 'fiscal.dart';
import 'inventory.dart';
import 'kit.dart';
import 'overview.dart';
import 'parties.dart';
import 'pos.dart';
import 'products.dart';
import 'quotations.dart';
import 'radar.dart';
import 'sales.dart';
import 'settings.dart';
import 'shopping.dart';
import 'zest.dart';

class Module {
  const Module(this.group, this.label, this.icon, this.page, {this.roles = management, this.needs = const [], this.platform = false});

  final bool platform;

  final String group;
  final String label;
  final IconData icon;
  final Widget Function(Panel panel) page;
  final List<String> roles;

  /// Any of these contracted modules opens the screen; empty means always.
  final List<String> needs;

  bool visible(Panel panel) => (!platform || panel.radar) && roles.contains(panel.role) && (needs.isEmpty || needs.any(panel.has));
}

const management = ['Owner', 'Manager'];
const front = ['Owner', 'Manager', 'Attendant'];
const everyone = ['Owner', 'Manager', 'Attendant', 'Kitchen'];

final modules = <Module>[
  Module('Operação', 'Visão geral', Icons.dashboard_outlined, OverviewPage.new, roles: front),
  Module('Operação', 'Checkout', Icons.point_of_sale, CheckoutPage.new, roles: front, needs: ['pedidos']),
  Module('Operação', 'Mesas', Icons.table_restaurant, TablesPage.new, roles: front, needs: ['pedidos']),
  Module('Operação', 'Distribuição', Icons.delivery_dining, DeliveryPage.new, roles: front, needs: ['pedidos']),
  Module('Operação', 'Câmera da cozinha', Icons.videocam_outlined, KitchenCameraPage.new, roles: everyone, needs: ['pedidos']),
  Module('Cadastros', 'Produtos', Icons.fastfood_outlined, ProductsPage.new, needs: ['cardapio']),
  Module('Cadastros', 'Cardápio', Icons.menu_book, MenuAdminPage.new, needs: ['cardapio']),
  Module('Cadastros', 'Clientes', Icons.people_outline, CustomersPage.new, roles: front, needs: ['clientes']),
  Module('Cadastros', 'Cupons', Icons.local_offer_outlined, CouponsPage.new, needs: ['pedidos']),
  Module('Cadastros', 'Fornecedores', Icons.store_outlined, SuppliersPage.new, needs: ['estoque']),
  Module('Gestão', 'Cotação', Icons.request_quote_outlined, QuotationsPage.new, needs: ['estoque']),
  Module('Gestão', 'Estoque', Icons.inventory_2_outlined, InventoryPage.new, needs: ['estoque']),
  Module('Gestão', 'Financeiro', Icons.account_balance_wallet_outlined, FinancePage.new, needs: ['financeiro']),
  Module('Gestão', 'Fiscal', Icons.receipt_long, FiscalPage.new, needs: ['fiscal', 'fiscal_nfce']),
  Module('Gestão', 'Contabilidade', Icons.calculate_outlined, AccountingPage.new),
  Module('Gestão', 'Avaliações', Icons.star_outline, RatingsPage.new, needs: ['pedidos']),
  Module('Inteligência', 'WhatsApp', Icons.chat_outlined, WhatsAppPage.new, roles: front, needs: ['whatsapp', 'ia']),
  Module('Inteligência', 'ZEST IA', Icons.smart_toy_outlined, ZestPage.new, needs: ['ia']),
  Module('Radar', 'Ofertas', Icons.campaign_outlined, RadarPage.new, platform: true),
  Module('Radar', 'Compras', Icons.shopping_cart_outlined, ShoppingPage.new),
  Module('Ajustes', 'Integrações', Icons.power_outlined, IntegrationsPage.new),
  Module('Ajustes', 'Configurações', Icons.settings_outlined, SettingsPage.new),
];

/// Every screen of the system, grouped, with big buttons.
class ModuleGrid extends StatelessWidget {
  const ModuleGrid({super.key, required this.panel});

  final Panel panel;

  @override
  Widget build(BuildContext context) {
    final mine = modules.where((m) => m.visible(panel)).toList();
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        for (final group in {for (final m in mine) m.group}) ...[
          Heading(group),
          GridView.extent(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            maxCrossAxisExtent: 130,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            children: [
              for (final module in mine.where((m) => m.group == group))
                Card(
                  margin: EdgeInsets.zero,
                  child: InkWell(
                    onTap: () => openPage<void>(context, module.page(panel)),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(module.icon, size: 32),
                        const SizedBox(height: 8),
                        Text(module.label, textAlign: TextAlign.center),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}
