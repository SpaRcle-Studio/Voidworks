/// Списки строк

namespace Texts
{
    bool Contains(const Vector<String>&in values, const String&in value)
    {
        for (uint i = 0; i < values.size(); ++i) {
            if (values[i] == value)
                return true;
        }
        return false;
    }
}
