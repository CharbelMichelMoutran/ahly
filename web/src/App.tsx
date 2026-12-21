import ElderApp from "./elder/ElderApp";
import FamilyApp from "./family/FamilyApp";
import { familySession } from "./lib/supabase";
import Story from "./story/Story";

/// Routes: / is the story page with the live demo inside it, /ahly and /family are each app on its own.
export default function App() {
  const path = window.location.pathname.replace(/\/+$/, "");
  if (path === "/ahly") return <ElderApp />;
  if (path === "/family") return <FamilyApp session={familySession} poll />;
  return <Story />;
}
