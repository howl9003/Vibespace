#include "../../admin.h"
#include "../../pages.h"
#include "../../archspace.h"

//CPortalUserData CPageAdminLink::mPortal;

// The admin handlers use the caller's portal record before they check access, and
// it is NULL for an ordinary player, so nobody else may get as far as a handler.
bool
CPageAdminLink::is_allowed(CPlayer *aPlayer)
{
	return ADMIN_TOOL->has_access(aPlayer);
}

bool
CPageAdminLink::get_conversion()
{
	if (!CPageHeadTitle::get_conversion()) 
		return false;

//	ITEM("DOMESTIC_MAIN", GETTEXT("[Domestic Main]"));
//	ITEM("CONCENTRATION_MODE", GETTEXT("[Concentration Mode]"));
//	ITEM("WHITEBOOK", GETTEXT("[Whitebook]"));
//	ITEM("PROJECT", GETTEXT("[Project]"));
//	ITEM("RESEARCH", GETTEXT("[Research]"));
//	ITEM("PLANET_MANAGEMENT", GETTEXT("[Planet Management]"));

	return true;
}
