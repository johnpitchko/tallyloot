import { Controller } from "@hotwired/stimulus";
import ApexCharts from "apexcharts";
import { formatCurrency } from "utils/currency";
import { readViewState, writeViewState } from "utils/view_state";
import {
  chartBase, gridTheme, xaxisLabels, yaxisLabels, legendTheme, CHART_COLORS, WHAT_IF_COLOR, WHAT_IF_DASH,
} from "utils/chart_theme";

// Connects to data-controller="chart"
export default class extends Controller {
  static targets = ["userFilter", "chartContainer"];
  static values = {
    labels: Array,
    accountData: Array,
    whatIfAccountData: { type: Array, default: [] },
    users: Array,
  };

  connect() {
    const saved = readViewState(this.element.id);
    if (saved.user && [...this.userFilterTarget.options].some((o) => o.value === saved.user)) {
      this.userFilterTarget.value = saved.user;
    }
    this.createChart();
  }

  disconnect() {
    this.chart?.destroy();
  }

  filter() {
    writeViewState(this.element.id, { user: this.userFilterTarget.value });
    this.chart?.destroy();
    this.createChart();
  }

  getFilteredData() {
    const selectedUserId = this.userFilterTarget.value;
    const showOwnerNames = selectedUserId === "all";
    const filteredAccounts = this.filterAccounts(this.accountDataValue, selectedUserId);
    const netWorthData = this.sumAccounts(filteredAccounts);

    const whatIfAccounts = this.filterAccounts(this.whatIfAccountDataValue, selectedUserId);
    const whatIfData = this.whatIfAccountDataValue.length ? this.sumAccounts(whatIfAccounts) : null;

    return { accountData: filteredAccounts, netWorthData, whatIfData, showOwnerNames };
  }

  filterAccounts(accounts, selectedUserId) {
    if (selectedUserId === "all") return accounts;

    const userId = parseInt(selectedUserId);
    return accounts.filter((account) => account.user_id === userId);
  }

  // Always calculate net worth from account data for consistency
  sumAccounts(accounts) {
    return this.labelsValue.map((_, periodIndex) => {
      return accounts.reduce((sum, account) => sum + (account.data[periodIndex] || 0), 0);
    });
  }

  createChart() {
    const { accountData, netWorthData, whatIfData, showOwnerNames } = this.getFilteredData();
    const whatIfSeries = whatIfData ? [{ name: "What-if", type: "line", data: whatIfData }] : [];

    // Build series: stacked bars per account + net worth line
    const series = [
      ...accountData.map((account) => ({
        name: showOwnerNames ? `${account.name} (${account.user_name})` : account.name,
        type: "bar",
        data: account.data,
      })),
      { name: "Net Worth", type: "line", data: netWorthData },
      ...whatIfSeries,
    ];

    const numAccounts = accountData.length;
    const numWhatIf = whatIfSeries.length;
    const strokeWidths = [...Array(numAccounts).fill(0), 3, ...Array(numWhatIf).fill(3)];
    const fillOpacities = [...Array(numAccounts).fill(0.85), 0.2, ...Array(numWhatIf).fill(1)];
    const fillTypes = [...Array(numAccounts).fill("solid"), "gradient", ...Array(numWhatIf).fill("solid")];
    const dashArray = [...Array(numAccounts + 1).fill(0), ...Array(numWhatIf).fill(WHAT_IF_DASH)];

    // Account bars cycle through palette; net worth line is always the primary green
    const accountColors = Array.from({ length: numAccounts }, (_, i) => CHART_COLORS[i % CHART_COLORS.length]);
    const colors = [...accountColors, "#4ae087", ...Array(numWhatIf).fill(WHAT_IF_COLOR)];

    const options = {
      chart: { ...chartBase, type: "line", height: 400, stacked: true, stackOnlyBar: true },
      series,
      xaxis: { categories: this.labelsValue, labels: xaxisLabels() },
      yaxis: { labels: yaxisLabels() },
      grid: gridTheme,
      tooltip: {
        theme: "dark",
        shared: true,
        intersect: false,
        followCursor: true,
        custom: ({ series, dataPointIndex, w }) => {
          const year = this.labelsValue[dataPointIndex];
          const agesStr = this.usersValue
            .map((user) => `${user.name}: ${year - user.birth_year}`)
            .join(", ");

          let html = '<div style="background: #1e1e1e; border: 1px solid #2f2f2f; padding: 12px; border-radius: 8px;">';
          html += `<div style="font-weight: bold; margin-bottom: 4px; color: #f5f5f5;">${year}</div>`;
          html += `<div style="font-size: 0.85em; margin-bottom: 8px; color: #a0a0a0;">${agesStr}</div>`;

          for (let i = 0; i < series.length; i++) {
            const value = series[i][dataPointIndex];
            if (value !== null && value !== undefined) {
              html += '<div style="display: flex; align-items: center; margin: 4px 0;">';
              html += `<span style="display: inline-block; width: 12px; height: 12px; background: ${w.globals.colors[i]}; margin-right: 8px; border-radius: 2px;"></span>`;
              html += `<span style="color: #f5f5f5; margin-right: 8px;">${w.globals.seriesNames[i]}:</span>`;
              html += `<span style="font-weight: bold; color: #f5f5f5;">${formatCurrency(value)}</span>`;
              html += "</div>";
            }
          }

          html += "</div>";
          return html;
        },
      },
      stroke: { width: strokeWidths, curve: "smooth", dashArray },
      plotOptions: { bar: { columnWidth: "60%" } },
      fill: {
        opacity: fillOpacities,
        type: fillTypes,
        gradient: {
          shade: "dark",
          type: "vertical",
          shadeIntensity: 0.5,
          gradientToColors: undefined,
          inverseColors: true,
          opacityFrom: 0.7,
          opacityTo: 0.2,
          stops: [0, 100],
        },
      },
      legend: legendTheme(),
      colors,
    };

    this.chart = new ApexCharts(this.chartContainerTarget, options);
    this.chart.render();
  }
}
