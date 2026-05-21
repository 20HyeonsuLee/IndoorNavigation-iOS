import UIKit

enum POISelectionMode {
    case start
    case destination(start: ManualRoutePoint?)
}

class POISelectionViewController: UIViewController, UITableViewDataSource, UITableViewDelegate, UISearchBarDelegate {

    private let building: BuildingResponse
    private let userCurrentFloorId: String?
    private let userCurrentFloorLevel: Int?
    private let mode: POISelectionMode

    private let headerView = UIView()
    private let buildingNameLabel = UILabel()
    private let buildingInfoLabel = UILabel()
    private let searchBar = UISearchBar()
    private let verticalPreferenceControl = UISegmentedControl(items: ["엘리베이터 우선", "계단 우선"])
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let activityIndicator = UIActivityIndicatorView(style: .large)
    private let emptyLabel = UILabel()

    /// 사용자 선택 수직 이동 수단 우선순위. 기본값 elevator (가장 일반적, 장애·노약자 접근성 우선).
    /// AR 시작 시 ARNavigationViewController 로 전달되어 pathfinding 요청에 반영.
    private var selectedVerticalPreference: VerticalPreference = .elevator

    private var allPOIs: [POIResponse] = []
    private var filteredPOIs: [POIResponse] = []
    private var searchWorkItem: DispatchWorkItem?

    private var floorIdToLevel: [String: Int] = [:]
    private var floors: [FloorResponse] = []

    init(building: BuildingResponse,
         userCurrentFloorId: String?,
         userCurrentFloorLevel: Int? = nil,
         mode: POISelectionMode = .destination(start: nil)) {
        self.building = building
        self.userCurrentFloorId = userCurrentFloorId
        self.userCurrentFloorLevel = userCurrentFloorLevel
        self.mode = mode
        super.init(nibName: nil, bundle: nil)
    }

    convenience init(building: BuildingResponse) {
        self.init(building: building, userCurrentFloorId: nil)
    }

    convenience init(buildingId: String, buildingName: String) {
        let building = BuildingResponse(
            buildingId: buildingId, name: buildingName, description: nil,
            latitude: nil, longitude: nil, status: "ACTIVE",
            createdAt: nil, updatedAt: nil
        )
        self.init(building: building, userCurrentFloorId: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = isSelectingStart ? "출발지 선택" : "목적지 선택"
        view.backgroundColor = .systemBackground

        setupHeader()
        setupSearchBar()
        setupVerticalPreferenceControl()
        setupTableView()
        setupActivityIndicator()
        setupEmptyLabel()
        fetchBuildingDetail()
        fetchPOIs()
    }

    // MARK: - Setup

    private func setupHeader() {
        headerView.backgroundColor = .systemBackground
        headerView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(headerView)

        buildingNameLabel.text = building.name
        buildingNameLabel.font = .systemFont(ofSize: 22, weight: .bold)
        buildingNameLabel.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(buildingNameLabel)

        var infoParts: [String] = []
        if let desc = building.description, !desc.isEmpty { infoParts.append(desc) }

        if infoParts.isEmpty {
            buildingInfoLabel.text = isSelectingStart ? "근처에 보이는 장소를 선택하세요." : "목적지를 선택하세요."
        } else {
            buildingInfoLabel.text = infoParts.joined(separator: " · ")
        }
        buildingInfoLabel.font = .systemFont(ofSize: 14)
        buildingInfoLabel.textColor = .secondaryLabel
        buildingInfoLabel.numberOfLines = 2
        buildingInfoLabel.isHidden = false
        buildingInfoLabel.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(buildingInfoLabel)

        let separator = UIView()
        separator.backgroundColor = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(separator)

        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            headerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            buildingNameLabel.topAnchor.constraint(equalTo: headerView.topAnchor, constant: 16),
            buildingNameLabel.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 20),
            buildingNameLabel.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -20),

            buildingInfoLabel.topAnchor.constraint(equalTo: buildingNameLabel.bottomAnchor, constant: 4),
            buildingInfoLabel.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 20),
            buildingInfoLabel.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -20),

            separator.topAnchor.constraint(equalTo: buildingInfoLabel.bottomAnchor, constant: 16),
            separator.leadingAnchor.constraint(equalTo: headerView.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: headerView.trailingAnchor),
            separator.heightAnchor.constraint(equalToConstant: 0.5),
            separator.bottomAnchor.constraint(equalTo: headerView.bottomAnchor),
        ])
    }

    private func setupSearchBar() {
        searchBar.placeholder = isSelectingStart ? "출발지 검색" : "목적지 검색 (예: 301호)"
        searchBar.delegate = self
        searchBar.searchBarStyle = .minimal
        searchBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(searchBar)

        NSLayoutConstraint.activate([
            searchBar.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            searchBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            searchBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }

    private func setupVerticalPreferenceControl() {
        verticalPreferenceControl.isHidden = isSelectingStart
        verticalPreferenceControl.selectedSegmentIndex = 0  // elevator (기본값)
        verticalPreferenceControl.translatesAutoresizingMaskIntoConstraints = false
        verticalPreferenceControl.addTarget(self, action: #selector(verticalPreferenceChanged), for: .valueChanged)
        view.addSubview(verticalPreferenceControl)

        NSLayoutConstraint.activate([
            verticalPreferenceControl.topAnchor.constraint(equalTo: searchBar.bottomAnchor, constant: 4),
            verticalPreferenceControl.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            verticalPreferenceControl.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
        ])
    }

    @objc private func verticalPreferenceChanged() {
        selectedVerticalPreference = verticalPreferenceControl.selectedSegmentIndex == 0 ? .elevator : .stairs
    }

    private func setupTableView() {
        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "POICell")
        tableView.keyboardDismissMode = .onDrag
        view.addSubview(tableView)

        let topAnchor = isSelectingStart ? searchBar.bottomAnchor : verticalPreferenceControl.bottomAnchor
        let topConstant: CGFloat = isSelectingStart ? 8 : 8
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: topAnchor, constant: topConstant),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func setupActivityIndicator() {
        activityIndicator.translatesAutoresizingMaskIntoConstraints = false
        activityIndicator.hidesWhenStopped = true
        view.addSubview(activityIndicator)

        NSLayoutConstraint.activate([
            activityIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            activityIndicator.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
    }

    private func setupEmptyLabel() {
        emptyLabel.text = isSelectingStart ? "등록된 출발지가 없습니다." : "등록된 목적지가 없습니다."
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.font = .systemFont(ofSize: 16)
        emptyLabel.textAlignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.isHidden = true
        view.addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
    }

    // MARK: - Data

    private func fetchBuildingDetail() {
        NetworkManager.shared.fetchBuildingDetail(buildingId: building.buildingId) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if case .success(let detail) = result {
                    let floors = detail.floors ?? []
                    self.floors = floors
                    var map: [String: Int] = [:]
                    for f in floors {
                        map[f.floorId] = f.level
                    }
                    self.floorIdToLevel = map
                    self.tableView.reloadData()
                }
                // 실패해도 fetchPOIs는 진행. 섹션은 빈 상태로 폴백.
            }
        }
    }

    private func fetchPOIs() {
        activityIndicator.startAnimating()
        tableView.isHidden = true
        emptyLabel.isHidden = true

        NetworkManager.shared.fetchPOIs(buildingId: building.buildingId) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.activityIndicator.stopAnimating()

                switch result {
                case .success(let pois):
                    let scoped = self.scopedPOIs(pois)
                    self.allPOIs = scoped
                    self.filteredPOIs = scoped
                    self.tableView.isHidden = false
                    self.emptyLabel.isHidden = !pois.isEmpty
                    self.tableView.reloadData()
                case .failure(let error):
                    self.showError(error.localizedDescription)
                }
            }
        }
    }

    private func showError(_ message: String) {
        let alert = UIAlertController(title: "오류", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "다시 시도", style: .default) { [weak self] _ in self?.fetchPOIs() })
        alert.addAction(UIAlertAction(title: "닫기", style: .cancel))
        present(alert, animated: true)
    }

    // MARK: - UISearchBarDelegate

    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        searchWorkItem?.cancel()

        let trimmed = searchText.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            filteredPOIs = allPOIs
            emptyLabel.isHidden = !filteredPOIs.isEmpty
            tableView.reloadData()
            return
        }

        let workItem = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            NetworkManager.shared.searchPOIs(buildingId: self.building.buildingId, query: trimmed) { [weak self] result in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    switch result {
                    case .success(let pois):
                        self.filteredPOIs = self.scopedPOIs(pois)
                    case .failure:
                        self.filteredPOIs = self.allPOIs.filter { ($0.name ?? "").localizedCaseInsensitiveContains(trimmed) }
                    }
                    self.emptyLabel.text = "'\(trimmed)' 검색 결과가 없습니다."
                    self.emptyLabel.isHidden = !self.filteredPOIs.isEmpty
                    self.tableView.reloadData()
                }
            }
        }
        searchWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: workItem)
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        searchBar.resignFirstResponder()
    }

    // MARK: - UITableViewDataSource

    func numberOfSections(in tableView: UITableView) -> Int {
        max(sortedFloors().count, 1)
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        poisForSection(section).count
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        let floors = sortedFloors()
        guard section < floors.count else { return nil }
        return "\(floors[section])층"
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "POICell", for: indexPath)
        let poi = poisForSection(indexPath.section)[indexPath.row]

        var config = cell.defaultContentConfiguration()
        config.text = poi.name ?? "(이름 없음)"
        config.image = iconForCategory(poi.category)
        config.secondaryText = categoryDisplayName(poi.category)
        cell.contentConfiguration = config
        cell.accessoryType = .disclosureIndicator
        return cell
    }

    // MARK: - UITableViewDelegate

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let poi = poisForSection(indexPath.section)[indexPath.row]

        // floorId/displayPoint 유효성 가드
        guard poi.displayPoint?.x != nil, poi.displayPoint?.y != nil, (poi.floorId ?? "").isEmpty == false else {
            let warn = UIAlertController(title: "안내", message: "이 장소에는 좌표 정보가 없어 길찾기를 시작할 수 없습니다.", preferredStyle: .alert)
            warn.addAction(UIAlertAction(title: "확인", style: .default))
            self.present(warn, animated: true)
            return
        }

        guard let routePoint = makeManualRoutePoint(from: poi) else {
            let warn = UIAlertController(title: "안내", message: "이 장소에는 좌표 정보가 부족합니다.", preferredStyle: .alert)
            warn.addAction(UIAlertAction(title: "확인", style: .default))
            self.present(warn, animated: true)
            return
        }

        if isSelectingStart {
            let alert = UIAlertController(
                title: poi.name ?? "출발지",
                message: "이 장소 앞으로 이동한 뒤 길찾기를 시작합니다.",
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: "다음", style: .default) { [weak self] _ in
                guard let self else { return }
                let vc = POISelectionViewController(
                    building: self.building,
                    userCurrentFloorId: routePoint.floorId,
                    userCurrentFloorLevel: routePoint.floorLevel,
                    mode: .destination(start: routePoint)
                )
                self.navigationController?.pushViewController(vc, animated: true)
            })
            alert.addAction(UIAlertAction(title: "취소", style: .cancel))
            present(alert, animated: true)
            return
        }

        let alert = UIAlertController(
            title: poi.name ?? "목적지",
            message: "이 목적지로 길찾기를 시작할까요?",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "시작", style: .default) { [weak self] _ in
            guard let self = self else { return }
            let arVC = ARNavigationViewController()
            arVC.buildingId = self.building.buildingId
            arVC.destinationName = poi.name ?? ""
            arVC.destinationId = poi.poiId
            arVC.floorId = self.selectedStartPoint?.floorId ?? poi.floorId ?? ""
            let dp = poi.displayPoint
            arVC.goal = Coordinate(x: dp?.x ?? 0, y: dp?.y ?? 0, z: dp?.z ?? 0)
            arVC.userCurrentFloorId = self.selectedStartPoint?.floorId ?? self.userCurrentFloorId
            arVC.userCurrentFloorLevel = self.selectedStartPoint?.floorLevel ?? self.userCurrentFloorId.flatMap { self.floorIdToLevel[$0] }
            arVC.verticalPreference = self.selectedVerticalPreference
            arVC.manualStartPoint = self.selectedStartPoint
            arVC.modalPresentationStyle = .fullScreen
            self.present(arVC, animated: true)
        })
        alert.addAction(UIAlertAction(title: "취소", style: .cancel))
        present(alert, animated: true)
    }

    // MARK: - Helpers

    private var isSelectingStart: Bool {
        if case .start = mode { return true }
        return false
    }

    private var selectedStartPoint: ManualRoutePoint? {
        if case .destination(let start) = mode { return start }
        return nil
    }

    private func scopedPOIs(_ pois: [POIResponse]) -> [POIResponse] {
        var result = pois
        if isSelectingStart,
           let floorId = userCurrentFloorId,
           !floorId.isEmpty {
            result = result.filter { $0.floorId == floorId }
        }
        return result
    }

    private func makeManualRoutePoint(from poi: POIResponse) -> ManualRoutePoint? {
        guard let floorId = poi.floorId,
              !floorId.isEmpty,
              let x = poi.displayPoint?.x,
              let y = poi.displayPoint?.y else { return nil }
        return ManualRoutePoint(
            poiId: poi.poiId,
            name: poi.name ?? poi.label ?? "출발지",
            floorId: floorId,
            floorLevel: floorIdToLevel[floorId] ?? userCurrentFloorLevel,
            routeNodeId: poi.routeNodeId,
            coordinate: Coordinate(x: x, y: y, z: poi.displayPoint?.z ?? 0)
        )
    }

    private func sortedFloors() -> [Int] {
        let levels = filteredPOIs.compactMap { poi -> Int? in
            guard let fid = poi.floorId else { return nil }
            return floorIdToLevel[fid]
        }
        return Set(levels).sorted()
    }

    private func poisForSection(_ section: Int) -> [POIResponse] {
        let floors = sortedFloors()
        guard section < floors.count else { return filteredPOIs }
        let target = floors[section]
        return filteredPOIs.filter { poi in
            guard let fid = poi.floorId, let lv = floorIdToLevel[fid] else { return false }
            return lv == target
        }
    }

    private func iconForCategory(_ category: String?) -> UIImage? {
        switch category {
        case "CLASSROOM": return UIImage(systemName: "book")
        case "OFFICE":    return UIImage(systemName: "person.crop.square")
        case "RESTROOM":  return UIImage(systemName: "toilet")
        case "EXIT":      return UIImage(systemName: "door.left.hand.open")
        case "ELEVATOR":  return UIImage(systemName: "arrow.up.arrow.down")
        case "STAIRCASE": return UIImage(systemName: "stairs")
        default:          return UIImage(systemName: "mappin")
        }
    }

    private func categoryDisplayName(_ category: String) -> String {
        switch category {
        case "CLASSROOM": return "강의실"
        case "OFFICE":    return "사무실"
        case "RESTROOM":  return "화장실"
        case "EXIT":      return "출입구"
        case "ELEVATOR":  return "엘리베이터"
        case "STAIRCASE": return "계단"
        case "OTHER":     return "기타"
        default:          return category
        }
    }
}
